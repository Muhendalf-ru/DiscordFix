$Action = "Menu"
$AllowedActions = @("Menu","Install","InstallDiscord","Repair","Uninstall","Status","Report","Help","About","Compatibility","Happ","Zapret","TelegramFix","TelegramStatus","TelegramDisable","ProxySelect","EngineSelect","EngineCheck")

if ($args.Count -gt 0) {
    for ($i = 0; $i -lt $args.Count; $i++) {
        $argValue = [string]$args[$i]

        if ($argValue -ieq "-Action") {
            if (($i + 1) -lt $args.Count) {
                $candidate = [string]$args[$i + 1]
                if ($AllowedActions -contains $candidate) {
                    $Action = $candidate
                }
                $i++
            }
            continue
        }

        if ($AllowedActions -contains $argValue) {
            $Action = $argValue
        }
    }
}

$ErrorActionPreference = "Stop"
# Отключаем встроенные progress-окна PowerShell, чтобы они не перекрывали текстовый интерфейс.
$ProgressPreference = "SilentlyContinue"
try {
    [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
    $OutputEncoding = [Console]::OutputEncoding
} catch {}
try { $Host.UI.RawUI.WindowTitle = "PESHERKINO FIX" } catch {}

# Единый пул endpoint-ов. Порт определяет совместимое ядро:
# 5555 = HTTP / Drover; 4444 = SOCKS5 / Droute.
# Формат добавления: hostname:port или IPv4:port.
$ProxyEndpointList = @(
    "dearly.netherus.com:5555",
    "nl.netherus.com:5555",
    "theboy.netherus.com:5555",
    "cdn.france.pesherkino.com:4444"
)
$ProxyServers = @(
    foreach ($endpoint in $ProxyEndpointList) {
        if ($endpoint -match '^(.+):5555$') { $Matches[1] }
    }
)
$DrouteProxyServers = @(
    foreach ($endpoint in $ProxyEndpointList) {
        if ($endpoint -match '^(.+):4444$') { $Matches[1] }
    }
)
$ProxyPort = 5555
$DrouteProxyPort = 4444
# IP-адреса резервных прокси: используются, если все доменные endpoints недоступны.
$ProxyFallbackIps = @(
    "177.3.252.184",
    "217.60.67.248",
    "144.31.232.107"
)
$ProxyHost = $ProxyServers[0]
$ProxyUri  = "http://" + $ProxyHost + ":" + $ProxyPort

$DiscordDownloadUrl = "https://discord.com/api/downloads/distributions/app/installers/latest?arch=x64&channel=stable&platform=win"

$ReleaseApi = "https://api.github.com/repos/hdrover/discord-drover/releases/latest"
$DrouteReleaseApi = "https://api.github.com/repos/snowluwu/droute/releases/latest"
$LocalDir   = Join-Path $env:LOCALAPPDATA "Pesherkino\DiscordDrover"
$DrouteLocalDir = Join-Path $env:LOCALAPPDATA "Pesherkino\Droute"
$EngineConfigDir = Join-Path $env:LOCALAPPDATA "Pesherkino\DiscordFix"
$EngineConfigFile = Join-Path $EngineConfigDir "engine.json"
$script:Engine = "drover"
$script:InstalledEngineState = "Unknown"
$script:DrouteProxySnapshot = $null
$script:DrouteProxyCandidates = @()
$script:ManualDrouteProxyHost = $null

# A missing or invalid preference always falls back to Drover for backwards compatibility.
try {
    if (Test-Path -LiteralPath $EngineConfigFile -PathType Leaf) {
        $engineConfig = Get-Content -LiteralPath $EngineConfigFile -Raw | ConvertFrom-Json
        if ([string]$engineConfig.engine -in @("drover","droute")) {
            $script:Engine = [string]$engineConfig.engine
        }
    }
} catch { $script:Engine = "drover" }
if($script:Engine -eq "droute" -and $DrouteProxyServers.Count -gt 0) {
    $ProxyHost = $DrouteProxyServers[0]
    $ProxyUri = "socks5://" + $ProxyHost + ":" + $DrouteProxyPort
}
$TelegramLocalDir = Join-Path $env:LOCALAPPDATA "Pesherkino\TelegramWebFix"
$TelegramCandidatesFile = Join-Path $TelegramLocalDir "telegram-ip-candidates.txt"
$TelegramIpFile = Join-Path $TelegramLocalDir "telegram-web-ip.cfg"
$TelegramBackupDir = Join-Path $TelegramLocalDir "backup"
$script:SessionEvents = New-Object System.Collections.Generic.List[string]
$script:DiagnosticErrors = New-Object System.Collections.Generic.List[string]
$script:AutoUploadAttempted = $false
$script:SupportUploadUrl = $null
$script:ProxySnapshot = $null
$script:ProxyCandidates = @()
$script:ManualProxyHost = $null
$script:LastDiagnostic = @()
$script:UseAnsi = $false
$script:MenuLayout = $null
$script:OriginalBackground = $null
$script:OriginalForeground = $null
try {
    $script:OriginalBackground = $Host.UI.RawUI.BackgroundColor
    $script:OriginalForeground = $Host.UI.RawUI.ForegroundColor
    $Host.UI.RawUI.BackgroundColor = [ConsoleColor]::Black
    $Host.UI.RawUI.ForegroundColor = [ConsoleColor]::Gray
} catch {}
try { $script:UseAnsi = [bool]$Host.UI.SupportsVirtualTerminal -and -not [Console]::IsOutputRedirected } catch {}
$script:Accent = [ConsoleColor]::DarkYellow

function Protect-ReportText {
    param([string]$Text)
    foreach ($entry in @(
        @{ Value = $env:LOCALAPPDATA; Label = "%LOCALAPPDATA%" },
        @{ Value = $env:USERPROFILE; Label = "%USERPROFILE%" }
    )) {
        if ($entry.Value) { $Text = $Text -replace [regex]::Escape($entry.Value), $entry.Label }
    }
    $Text = $Text -replace '(?i)(https?://)[^/\s@]+@', '$1[credentials]@'
    $Text = $Text -replace '(?im)((?:authorization|cookie)\s*[=:]\s*)[^\r\n]+', '$1[hidden]'
    return ($Text -replace '(?i)((?:token|password)\s*[=:]\s*)[^\s;]+', '$1[hidden]')
}

function Write-Accent {
    param([string]$Text, [switch]$NoNewline)
    if ($script:UseAnsi) {
        $esc = [char]27
        Write-Host ("${esc}[38;2;255;171;88m" + $Text + "${esc}[0m") -NoNewline:$NoNewline
    }
    else { Write-Host $Text -ForegroundColor $script:Accent -NoNewline:$NoNewline }
}

function Get-TuiWidth {
    $available = 72
    try { if ([Console]::WindowWidth -gt 0) { $available = [Console]::WindowWidth - 5 } } catch {}
    return [Math]::Max(24, [Math]::Min(72, $available))
}

function Write-InstallStage {
    param([int]$Step, [int]$Total, [string]$Text)
    Write-Accent ("[$Step/$Total] $Text")
    $script:SessionEvents.Add(("{0:HH:mm:ss} | {1}/{2} | {3}" -f [DateTime]::Now,$Step,$Total,$Text))
}


function Add-DiagnosticError {
    param([object]$ErrorRecord,[string]$Context = "Ошибка выполнения",[string]$Message)
    $parts = New-Object System.Collections.Generic.List[string]
    $parts.Add("Контекст: " + $Context)
    $parts.Add("Время: " + [DateTimeOffset]::Now.ToString("o"))
    if ($ErrorRecord -is [System.Management.Automation.ErrorRecord]) {
        $parts.Add("Исключение: " + $ErrorRecord.Exception.ToString())
        $parts.Add("FullyQualifiedErrorId: " + $ErrorRecord.FullyQualifiedErrorId)
        $parts.Add("CategoryInfo: " + $ErrorRecord.CategoryInfo.ToString())
        if ($ErrorRecord.TargetObject) { $parts.Add("TargetObject: " + [string]$ErrorRecord.TargetObject) }
        if ($ErrorRecord.InvocationInfo) {
            $inv = $ErrorRecord.InvocationInfo
            if ($inv.MyCommand) { $parts.Add("Command: " + $inv.MyCommand.Name) }
            if ($inv.ScriptName) { $parts.Add("Script: " + $inv.ScriptName) }
            if ($inv.ScriptLineNumber) { $parts.Add("Line: " + $inv.ScriptLineNumber + "; column: " + $inv.OffsetInLine) }
            if ($inv.Line) { $parts.Add("SourceLine: " + $inv.Line.Trim()) }
            if ($inv.PositionMessage) { $parts.Add("Position: " + $inv.PositionMessage) }
        }
        if ($ErrorRecord.ScriptStackTrace) { $parts.Add("ScriptStackTrace: " + $ErrorRecord.ScriptStackTrace) }
    }
    elseif ($Message) { $parts.Add("Сообщение: " + $Message) }
    elseif ($ErrorRecord) { $parts.Add("Сообщение: " + [string]$ErrorRecord) }
    $entry = Protect-ReportText ($parts -join [Environment]::NewLine)
    $script:DiagnosticErrors.Add($entry)
    if ($script:DiagnosticErrors.Count -gt 50) { $script:DiagnosticErrors.RemoveAt(0) }
    $script:SessionEvents.Add(("{0:HH:mm:ss} | ERROR | {1}" -f [DateTime]::Now,(Protect-ReportText $Context)))
}

function Send-DiagnosticReport {
    param([string]$Reason = "Ручная выгрузка логов")
    $reportPath = Save-DiagnosticReport
    if ([string]::IsNullOrWhiteSpace([string]$reportPath) -or -not (Test-Path -LiteralPath $reportPath -PathType Leaf)) {
        Write-C "Не удалось подготовить файл диагностики. Проверьте доступ к папке отчётов." Red
        return $null
    }
    $zipPath = [IO.Path]::ChangeExtension($reportPath, ".zip")
    try {
        Compress-Archive -LiteralPath $reportPath -DestinationPath $zipPath -CompressionLevel Optimal -Force -ErrorAction Stop
        $zipInfo = Get-Item -LiteralPath $zipPath -ErrorAction Stop
        if ($zipInfo.Length -gt 4MB) { throw "Архив превышает лимит анонимной загрузки Beacon (4 МБ): $($zipInfo.Length) bytes." }
        $boundary = "----PesherkinoFix" + [Guid]::NewGuid().ToString("N")
        $nl = [Environment]::NewLine
        $fileBytes = [IO.File]::ReadAllBytes($zipPath)
        $head = "--" + $boundary + $nl + 'Content-Disposition: form-data; name="file"; filename="Pesherkino-diagnostics.zip"' + $nl + "Content-Type: application/zip" + $nl + $nl
        $tail = $nl + "--" + $boundary + "--" + $nl
        $headBytes = [Text.Encoding]::UTF8.GetBytes($head)
        $tailBytes = [Text.Encoding]::UTF8.GetBytes($tail)
        $oldTls = [Net.ServicePointManager]::SecurityProtocol
        try {
            [Net.ServicePointManager]::SecurityProtocol = $oldTls -bor [Net.SecurityProtocolType]::Tls12
            $request = [Net.HttpWebRequest]::Create("https://beacon.host/v1/upload")
            $request.Method = "POST"
            $request.ContentType = "multipart/form-data; boundary=$boundary"
            $request.UserAgent = "PESHERKINO-FIX/2.1"
            $request.Headers.Add("X-Beacon-Client", "pesherkino-fix/2.1")
            $request.Timeout = 25000
            $request.ReadWriteTimeout = 25000
            $request.KeepAlive = $false
            $request.ContentLength = [long]($headBytes.Length + $fileBytes.Length + $tailBytes.Length)
            $stream = $request.GetRequestStream()
            try {
                $stream.Write($headBytes,0,$headBytes.Length)
                $stream.Write($fileBytes,0,$fileBytes.Length)
                $stream.Write($tailBytes,0,$tailBytes.Length)
            } finally { $stream.Dispose() }
            $response = $request.GetResponse()
            try {
                $reader = New-Object IO.StreamReader($response.GetResponseStream())
                try { $url = $reader.ReadToEnd().Trim() } finally { $reader.Dispose() }
            } finally { $response.Dispose() }
        } finally { [Net.ServicePointManager]::SecurityProtocol = $oldTls }
        if ($url -notmatch '^https://[a-z0-9-]+\.beacon\.host(?:/[^ \r\n]*)?
    param([string]$Message, [string]$Advice = "Выберите «Проверить соединение», затем сохраните отчёт для @pesherkino_support.")
    Write-C ("[Ошибка] " + $Message) Red
    Write-C ("Что сделать: " + $Advice) Yellow
}

function Write-C {
    param([string]$Text, [ConsoleColor]$Color = [ConsoleColor]::Gray)
    $script:SessionEvents.Add(("{0:HH:mm:ss} | {1}" -f [DateTime]::Now,(Protect-ReportText $Text)))
    # Keep reports compact during long sessions.
    if ($script:SessionEvents.Count -gt 300) { $script:SessionEvents.RemoveAt(0) }
    if ($Color -eq [ConsoleColor]::Cyan) { Write-Accent $Text }
    else { Write-Host $Text -ForegroundColor $Color }
}

function Show-Header {
    Clear-Host
    Write-Host "PESHERKINO " -NoNewline -ForegroundColor White
    Write-Accent "FIX"
    Write-Host "Работаем ради вас" -ForegroundColor Gray
    $engineLabel = switch ($script:InstalledEngineState) {
        "Checking" { "Проверка..." }
        "NotInstalled" { "Не установлено" }
        "Partial" { "Не определено · требуется проверка" }
        default { if($script:Engine -eq "droute"){"Droute · SOCKS5"}else{"Drover · HTTP"} }
    }
    Write-Host ("Ядро Discord Fix: " + $engineLabel) -ForegroundColor DarkCyan
    Write-Host ("─" * (Get-TuiWidth)) -ForegroundColor DarkGray
    Write-Host ""
}

function Add-UniquePath {
    param(
        [System.Collections.Generic.List[string]]$List,
        [string]$Path
    )

    if ([string]::IsNullOrWhiteSpace($Path)) { return }

    try {
        $full = [IO.Path]::GetFullPath(
            [Environment]::ExpandEnvironmentVariables($Path.Trim().Trim('"'))
        ).TrimEnd('\')
    }
    catch { return }

    if (-not (Test-Path -LiteralPath $full -PathType Container)) { return }

    if (-not $List.Contains($full)) {
        $List.Add($full)
    }
}

function Add-RootFromExecutable {
    param(
        [System.Collections.Generic.List[string]]$Roots,
        [string]$ExecutablePath
    )

    if ([string]::IsNullOrWhiteSpace($ExecutablePath)) { return }

    $exe = [Environment]::ExpandEnvironmentVariables($ExecutablePath.Trim().Trim('"'))
    if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) { return }

    $dir = Split-Path -Parent $exe
    $name = [IO.Path]::GetFileName($exe)

    if ($name -ieq "Update.exe") {
        Add-UniquePath -List $Roots -Path $dir
        return
    }

    if ($name -in @("Discord.exe","DiscordCanary.exe","DiscordPTB.exe")) {
        $leaf = Split-Path -Leaf $dir
        if ($leaf -like "app-*") {
            Add-UniquePath -List $Roots -Path (Split-Path -Parent $dir)
        }
        else {
            Add-UniquePath -List $Roots -Path $dir
        }
    }
}

function Add-RootFromCommand {
    param(
        [System.Collections.Generic.List[string]]$Roots,
        [string]$Command
    )

    if ([string]::IsNullOrWhiteSpace($Command)) { return }

    $exe = $null

    if ($Command -match '^\s*"([^"]+\.exe)"') {
        $exe = $Matches[1]
    }
    elseif ($Command -match '^\s*([^\s]+\.exe)') {
        $exe = $Matches[1]
    }

    if ($exe) {
        Add-RootFromExecutable -Roots $Roots -ExecutablePath $exe
    }
}

function Get-DiscordBaseDirs {
    $roots = New-Object System.Collections.Generic.List[string]

    foreach ($p in @(
        (Join-Path $env:LOCALAPPDATA "Discord"),
        (Join-Path $env:LOCALAPPDATA "DiscordCanary"),
        (Join-Path $env:LOCALAPPDATA "DiscordPTB")
    )) {
        Add-UniquePath -List $roots -Path $p
    }

    foreach ($key in @(
        "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\Discord",
        "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\DiscordCanary",
        "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\DiscordPTB"
    )) {
        if (-not (Test-Path $key)) { continue }

        try {
            $item = Get-ItemProperty -Path $key -ErrorAction Stop

            if ($item.InstallLocation) {
                $loc = [Environment]::ExpandEnvironmentVariables([string]$item.InstallLocation)
                $leaf = Split-Path -Leaf ($loc.TrimEnd('\'))

                if ($leaf -like "app-*") {
                    Add-UniquePath -List $roots -Path (Split-Path -Parent $loc)
                }
                else {
                    Add-UniquePath -List $roots -Path $loc
                }
            }

            if ($item.UninstallString) {
                Add-RootFromCommand -Roots $roots -Command ([string]$item.UninstallString)
            }
        }
        catch {}
    }

    foreach ($key in @(
        "HKCU:\Software\Classes\Discord\shell\open\command",
        "HKCU:\Software\Classes\DiscordCanary\shell\open\command",
        "HKCU:\Software\Classes\DiscordPTB\shell\open\command"
    )) {
        if (-not (Test-Path $key)) { continue }

        try {
            $command = (Get-Item -Path $key -ErrorAction Stop).GetValue("")
            Add-RootFromCommand -Roots $roots -Command ([string]$command)
        }
        catch {}
    }

    try {
        Get-ChildItem -Path $env:LOCALAPPDATA -Directory -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -like "Discord*" } |
            ForEach-Object {
                if ((Test-Path (Join-Path $_.FullName "Update.exe")) -or
                    (Get-ChildItem -Path $_.FullName -Directory -Filter "app-*" -ErrorAction SilentlyContinue | Select-Object -First 1)) {
                    Add-UniquePath -List $roots -Path $_.FullName
                }
            }
    }
    catch {}

    return @($roots)
}

function Get-DiscordDirs {
    $dirs = New-Object System.Collections.Generic.List[string]
    $exeNames = @("Discord.exe","DiscordCanary.exe","DiscordPTB.exe")

    foreach ($root in @(Get-DiscordBaseDirs)) {
        foreach ($exe in $exeNames) {
            if (Test-Path -LiteralPath (Join-Path $root $exe) -PathType Leaf) {
                Add-UniquePath -List $dirs -Path $root
                break
            }
        }

        try {
            Get-ChildItem -Path $root -Directory -Filter "app-*" -ErrorAction SilentlyContinue |
                ForEach-Object {
                    $dir = $_.FullName
                    foreach ($exe in $exeNames) {
                        if (Test-Path -LiteralPath (Join-Path $dir $exe) -PathType Leaf) {
                            Add-UniquePath -List $dirs -Path $dir
                            break
                        }
                    }
                }
        }
        catch {}
    }

    return @($dirs)
}

function Test-OfficialDiscordDownloadUri {
    param([uri]$Uri)

    if (-not $Uri.IsAbsoluteUri -or $Uri.Scheme -ne "https" -or
        $Uri.Port -ne 443 -or $Uri.UserInfo) { return $false }

    foreach ($domain in @("discord.com", "discordapp.com", "discordapp.net")) {
        if ($Uri.DnsSafeHost -ieq $domain -or
            $Uri.DnsSafeHost.EndsWith("." + $domain, [StringComparison]::OrdinalIgnoreCase)) {
            return $true
        }
    }
    return $false
}

function New-DownloadProgressState {
    param([long]$ElapsedMs)
    $samples = New-Object 'System.Collections.Generic.List[object]'
    $samples.Add([pscustomobject]@{Bytes=0L; Ms=$ElapsedMs})
    return [pscustomobject]@{Samples=$samples; LastDrawMs=$ElapsedMs-1000}
}

function Update-DownloadProgress {
    param([object]$State, [long]$Bytes, [long]$ExpectedBytes, [long]$ElapsedMs)
    $State.Samples.Add([pscustomobject]@{Bytes=$Bytes; Ms=$ElapsedMs})
    # Use the recent five-second window rather than the average since startup.
    while ($State.Samples.Count -gt 2 -and $State.Samples[1].Ms -le ($ElapsedMs-5000)) { $State.Samples.RemoveAt(0) }
    $first = $State.Samples[0]
    $speed = [Math]::Max(0,($Bytes-$first.Bytes)) / [Math]::Max(0.1,($ElapsedMs-$first.Ms)/1000.0)
    $progress = @{ Activity="Скачивание Discord"; Status=("{0:N1} МБ · {1:N1} МБ/с" -f ($Bytes/1MB),($speed/1MB)) }
    if ($ExpectedBytes -gt 0) {
        $progress.Status = "{0:N1} / {1:N1} МБ · {2:N1} МБ/с" -f ($Bytes/1MB),($ExpectedBytes/1MB),($speed/1MB)
        $progress.PercentComplete = [int][Math]::Min(100,$Bytes*100.0/$ExpectedBytes)
        if ($speed -gt 0) { $progress.SecondsRemaining = [int][Math]::Min([int]::MaxValue,[Math]::Max(0,($ExpectedBytes-$Bytes)/$speed)) }
    }
    Write-Progress @progress
}

function ConvertTo-NativeArgument {
    param([AllowEmptyString()][string]$Value)
    # Quote for ProcessStartInfo.Arguments (Windows CRT); no cmd or PowerShell shell.
    return '"' + (($Value -replace '(\\*)"', '$1$1\"') -replace '(\\+)$', '$1$1') + '"'
}

function Receive-DiscordInstallerWithCurl {
    param([string]$CurlPath, [uri]$Uri, [string]$OutFile, [long]$ExpectedBytes,
        [Diagnostics.Stopwatch]$Watch, [switch]$UseProxy)
    if (-not (Test-OfficialDiscordDownloadUri $Uri)) { throw "Недопустимый адрес загрузки Discord." }
    $remaining = [int][Math]::Floor(1200-$Watch.Elapsed.TotalSeconds)
    if ($remaining -le 0) { throw "Превышено время загрузки Discord (20 минут)." }
    $proxy = if ($UseProxy) { $ProxyUri } else { '' }
    $arguments = @('--disable','--fail','--silent','--show-error','--proto','=https',
        '--connect-timeout','30','--max-time',[string]$remaining,'--max-filesize',[string](512MB),
        '--proxy',$proxy,'--noproxy','','--user-agent','Pesherkino-Discord-Installer',
        '--output',$OutFile,'--write-out','%{http_code}',$Uri.AbsoluteUri)
    # No --location: redirects were validated above, and a new redirect must fail.
    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = $CurlPath
    $info.Arguments = ($arguments | ForEach-Object { ConvertTo-NativeArgument $_ }) -join ' '
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $process = New-Object Diagnostics.Process
    $process.StartInfo = $info
    $state = New-DownloadProgressState $Watch.ElapsedMilliseconds
    try {
        if (-not $process.Start()) { throw "Не удалось запустить curl.exe." }
        $stdout = $process.StandardOutput.ReadToEndAsync()
        $stderr = $process.StandardError.ReadToEndAsync()
        while (-not $process.WaitForExit(250)) {
            $size = 0L
            if (Test-Path -LiteralPath $OutFile) { $size = (Get-Item -LiteralPath $OutFile).Length }
            if ($size -gt 512MB -or $Watch.Elapsed.TotalMinutes -ge 20) { throw "Превышен лимит размера или времени загрузки Discord." }
            if (($Watch.ElapsedMilliseconds-$state.LastDrawMs) -ge 1000) {
                Update-DownloadProgress $state $size $ExpectedBytes $Watch.ElapsedMilliseconds
                # Rendering may be slow in Windows PowerShell. Throttle after rendering.
                $state.LastDrawMs = $Watch.ElapsedMilliseconds
            }
        }
        $process.WaitForExit()
        $httpCode = $stdout.Result.Trim()
        $errorText = $stderr.Result.Trim()
        if ($process.ExitCode -ne 0) {
            if ($errorText.Length -gt 500) { $errorText = $errorText.Substring(0,500) }
            throw "curl.exe завершился с кодом $($process.ExitCode): $errorText"
        }
        if ($httpCode -ne '200') { throw "Сервер загрузки вернул HTTP $httpCode. Автоматические перенаправления curl отключены." }
        $size = (Get-Item -LiteralPath $OutFile -ErrorAction Stop).Length
        if ($size -eq 0 -or $size -gt 512MB -or ($ExpectedBytes -gt 0 -and $size -ne $ExpectedBytes)) {
            throw "Установщик Discord скачан не полностью или превышает допустимый размер."
        }
    }
    finally {
        try { if ($process.Id -and -not $process.HasExited) { $process.Kill(); $process.WaitForExit(5000) | Out-Null } } catch {}
        $process.Dispose()
    }
}

function Receive-DiscordInstaller {
    param([string]$OutFile, [switch]$UseProxy)

    # Validate every redirect; never follow an HTTP URL or a third-party mirror.
    $uri = [uri]$DiscordDownloadUrl
    $oldTls = [Net.ServicePointManager]::SecurityProtocol
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $curl = Get-Command curl.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    try {
        [Net.ServicePointManager]::SecurityProtocol = $oldTls -bor [Net.SecurityProtocolType]::Tls12
        for ($hop = 0; $hop -lt 10; $hop++) {
            if (-not (Test-OfficialDiscordDownloadUri -Uri $uri)) {
                throw "Загрузка перенаправлена на неофициальный или небезопасный адрес: $uri"
            }
            $request = [Net.HttpWebRequest]::Create($uri)
            $request.AllowAutoRedirect = $false
            $request.Timeout = 30000
            $request.ReadWriteTimeout = 30000
            $request.UserAgent = "Pesherkino-Discord-Installer"
            $request.Proxy = $null
            if ($UseProxy) { $request.Proxy = New-Object Net.WebProxy($ProxyUri) }
            $response = $null
            $inputStream = $null
            $outputStream = $null
            try {
                $response = $request.GetResponse()
                $code = [int]$response.StatusCode
                if ($code -in @(301,302,303,307,308)) {
                    $location = $response.Headers["Location"]
                    if (-not $location) { throw "Discord вернул перенаправление без адреса." }
                    $uri = New-Object Uri($uri, $location)
                    continue
                }
                if ($code -ne 200) { throw "Сервер загрузки Discord вернул HTTP $code." }
                if ($response.ContentLength -gt 512MB) { throw "Установщик Discord слишком большой." }

                if ($curl) {
                    $expectedBytes = $response.ContentLength
                    $response.Close()
                    $response = $null
                    Write-C "[*] Загрузка через curl.exe." Gray
                    Receive-DiscordInstallerWithCurl -CurlPath $curl.Source -Uri $uri -OutFile $OutFile -ExpectedBytes $expectedBytes -Watch $watch -UseProxy:$UseProxy
                    return
                }

                $inputStream = $response.GetResponseStream()
                $outputStream = [IO.File]::Create($OutFile)
                $buffer = New-Object byte[] 65536
                $total = 0L
                $state = New-DownloadProgressState $watch.ElapsedMilliseconds
                while (($read = $inputStream.Read($buffer,0,$buffer.Length)) -gt 0) {
                    $total += $read
                    if ($total -gt 512MB -or $watch.Elapsed.TotalMinutes -ge 20) {
                        throw "Превышен лимит размера или времени загрузки Discord."
                    }
                    $outputStream.Write($buffer,0,$read)
                    if (($watch.ElapsedMilliseconds - $state.LastDrawMs) -ge 1000) {
                        Update-DownloadProgress $state $total $response.ContentLength $watch.ElapsedMilliseconds
                        $state.LastDrawMs = $watch.ElapsedMilliseconds
                    }
                }
                if ($total -eq 0 -or ($response.ContentLength -gt 0 -and $total -ne $response.ContentLength)) {
                    throw "Установщик Discord скачан не полностью."
                }
                return
            }
            finally {
                if ($outputStream) { $outputStream.Dispose() }
                if ($inputStream) { $inputStream.Dispose() }
                if ($response) { $response.Close() }
            }
        }
        throw "Слишком много перенаправлений при загрузке Discord."
    }
    finally {
        [Net.ServicePointManager]::SecurityProtocol = $oldTls
        Write-Progress -Activity "Скачивание Discord" -Completed
    }
}

function Assert-DiscordInstallerSignature {
    param([string]$Path)

    $signature = Get-AuthenticodeSignature -LiteralPath $Path
    if ($signature.Status -ne "Valid" -or -not $signature.SignerCertificate) {
        throw ("Цифровая подпись DiscordSetup.exe не прошла проверку: " + $signature.Status)
    }
    $publisher = $signature.SignerCertificate.GetNameInfo([Security.Cryptography.X509Certificates.X509NameType]::SimpleName, $false)
    if ($publisher -notmatch '^Discord,? Inc\.?$') {
        throw "Установщик подписан неизвестным издателем: $publisher"
    }
    Write-C ("[OK] Действительная цифровая подпись: " + $publisher) Green
}

function Install-DiscordApplication {
    # Only install Stable; existing PTB/Canary installations are left in place.
    if (@(Get-DiscordDirs | Where-Object {
        Test-Path -LiteralPath (Join-Path $_ "Discord.exe") -PathType Leaf
    }).Count -gt 0) {
        Write-C "[OK] Discord Stable уже установлен. Настраиваю подключение." Green
        return $true
    }
    if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT -or
        -not [Environment]::Is64BitOperatingSystem) {
        Show-ActionError "Установка Discord поддерживается на 64-битной Windows." "Запустите скрипт на компьютере с 64-битной Windows."
        return $false
    }

    $work = Join-Path ([IO.Path]::GetTempPath()) ("pesherkino-discord-" + [Guid]::NewGuid().ToString("N"))
    $setupProcess = $null
    $keepWork = $false
    New-Item -ItemType Directory -Path $work -Force | Out-Null
    try {
        $setup = Join-Path $work "DiscordSetup.exe"
        Write-InstallStage 1 7 "Скачивание Discord"
        $proxyCheck = Get-ProxySnapshot -Refresh
        if ($proxyCheck.SelectedHost) {
            Write-C ("[*] Выбран прокси " + $proxyCheck.SelectedHost + ":" + $ProxyPort + " (" + $proxyCheck.SelectedLatencyMs + " мс).") Cyan
        }
        else { Write-C "[!] Оба прокси недоступны для Discord. Попробую прямую загрузку официального установщика." Yellow }
        Write-C "[*] Скачиваю оригинальный Discord Stable через Pesherkino proxy..." Cyan
        if($script:Engine -eq "droute") {
            Write-C "[*] SOCKS5 используется ядром Droute после установки Discord; установщик загружаю напрямую." Cyan
            Receive-DiscordInstaller -OutFile $setup
        } else {
            try {
                Receive-DiscordInstaller -OutFile $setup -UseProxy
            }
            catch {
                Write-C ("[!] Загрузка через proxy не удалась: " + $_.Exception.Message) Yellow
                Write-C "[*] Пробую прямое подключение к официальным серверам Discord..." Cyan
                Remove-Item -LiteralPath $setup -Force -ErrorAction SilentlyContinue
                Receive-DiscordInstaller -OutFile $setup
            }
        }
        Write-InstallStage 2 7 "Проверка цифровой подписи"
        Assert-DiscordInstallerSignature -Path $setup
        Stop-Discord
        Write-InstallStage 3 7 "Установка приложения"
        Write-C "Дождитесь завершения официального установщика Discord." Gray
        $setupProcess = Start-Process -FilePath $setup -PassThru
        $watch = [Diagnostics.Stopwatch]::StartNew()
        while (-not $setupProcess.WaitForExit(1000)) {
            if ($watch.Elapsed.TotalMinutes -ge 5) {
                $keepWork = $true
                throw "Установщик ещё работает. Завершите установку в его окне, затем выберите основное действие в меню."
            }
        }
        if ($setupProcess.ExitCode -ne 0) {
            throw ("Установщик Discord завершился с кодом " + $setupProcess.ExitCode + ". Лог: %LOCALAPPDATA%\SquirrelTemp\SquirrelSetup.log")
        }
        # Some installers delegate extraction to a child process.
        $deadline = [DateTime]::UtcNow.AddSeconds(60)
        do {
            $stableDirs = @(Get-DiscordDirs | Where-Object {
                Test-Path -LiteralPath (Join-Path $_ "Discord.exe") -PathType Leaf
            })
            if ($stableDirs.Count -gt 0) { break }
            Start-Sleep -Seconds 1
        } while ([DateTime]::UtcNow -lt $deadline)
        if ($stableDirs.Count -eq 0) { throw "Установщик завершился, но Discord.exe не найден. Проверьте окно и лог установки." }

        Stop-Discord
        Write-C "[OK] Discord Stable установлен. Далее устанавливаю Drover." Green
        return $true
    }
    catch {
        Show-ActionError -ErrorRecord $_ "Проверьте окно установщика и соединение. Для загрузки прокси должен разрешать discord.com и *.discordapp.net. Сохраните отчёт при повторной ошибке."
        return $false
    }
    finally {
        if ($setupProcess -and -not $setupProcess.HasExited) { $keepWork = $true }
        if (-not $keepWork) { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

function Start-DiscordForLogin {
    $network = Get-ProxySnapshot -Refresh
    if (-not $network.SelectedHost) { throw "Оба прокси недоступны. Discord не запущен." }

    $candidates = @()
    foreach ($dir in @(Get-ActiveDiscordDirs)) {
        if ((Get-DroverState -Dir $dir) -ne "Pesherkino") { continue }

        if($script:Engine -eq "drover") {
            # Drover configuration is generated only for the Drover engine.
            $iniPath = Join-Path $dir "drover.ini"
            $ini = "[drover]" + [Environment]::NewLine + "proxy = " + $ProxyUri + [Environment]::NewLine
            [IO.File]::WriteAllText($iniPath,$ini,[Text.Encoding]::ASCII)
        }

        foreach ($exe in @("Discord.exe","DiscordPTB.exe","DiscordCanary.exe")) {
            $path = Join-Path $dir $exe
            if (Test-Path -LiteralPath $path -PathType Leaf) {
                $candidates += [pscustomobject]@{ Directory = $dir; Path = $path; Stable = ($exe -eq "Discord.exe") }
                break
            }
        }
    }
    $target = $candidates | Sort-Object Stable -Descending | Select-Object -First 1
    if (-not $target) { throw "Актуальная версия Discord с настроенным подключением не найдена. Выберите «Восстановить подключение»." }

    Start-Process -FilePath $target.Path -WorkingDirectory $target.Directory | Out-Null
    $activePort = if($script:Engine -eq "droute"){$DrouteProxyPort}else{$ProxyPort}
    Write-C ("[OK] Discord запущен через " + $ProxyHost + ":" + $activePort + ".") Green
    Write-C "Войдите в окне Discord: почта/пароль и 2FA либо QR-код с телефона." White
}
function Install-DiscordAndDrover {
    Show-Header
    if (Install-DiscordApplication) {
        if (Deploy-Drover -Mode Install -ContinueInstallation) {
            try { Start-DiscordForLogin }
            catch { Show-ActionError -ErrorRecord $_ "Запустите Discord вручную или выберите «Восстановить подключение»." }
        }
    }
}

function Get-DroverState {
    param([string]$Dir)

    if($script:Engine -eq "droute") { return (Get-DrouteState -Dir $Dir) }

    $dll = Join-Path $Dir "version.dll"
    $ini = Join-Path $Dir "drover.ini"
    $packet = Join-Path $Dir "drover-packet.bin"

    $hasDll = Test-Path -LiteralPath $dll -PathType Leaf
    $hasIni = Test-Path -LiteralPath $ini -PathType Leaf
    $hasPacket = Test-Path -LiteralPath $packet -PathType Leaf

    if (-not $hasDll -and -not $hasIni -and -not $hasPacket) {
        return "NotInstalled"
    }

    if ($hasIni) {
        try {
            $text = Get-Content -LiteralPath $ini -Raw -ErrorAction Stop
            foreach ($knownProxy in (@($ProxyServers) + @($ProxyFallbackIps))) {
                if ($text -match [regex]::Escape($knownProxy)) {
                    if ($hasDll) { return "Pesherkino" }
                    return "PesherkinoPartial"
                }
            }
        }
        catch {}
    }

    if ($hasDll -and $hasIni) { return "OtherDrover" }
    return "Partial"
}

function Stop-Discord {
    $found = $false

    foreach ($name in @("Discord","DiscordCanary","DiscordPTB")) {
        $procs = @(Get-Process -Name $name -ErrorAction SilentlyContinue)
        if ($procs.Count -gt 0) {
            $found = $true
            $procs | Stop-Process -Force -ErrorAction SilentlyContinue
        }
    }

    if ($found) {
        Write-C "[*] Запущенный Discord закрыт." Cyan
        Start-Sleep -Milliseconds 1000
    }
}

function Test-ProxyConnect {
    param(
        [Parameter(Mandatory=$true)][string]$TargetHost,
        [int]$TargetPort = 443,
        [string]$ProxyServer
    )

    $client = $null
    $reader = $null

    try {
        $client = New-Object System.Net.Sockets.TcpClient
        if ([string]::IsNullOrWhiteSpace($ProxyServer)) { $ProxyServer = $script:ProxyHost }
        $async = $client.BeginConnect($ProxyServer,$ProxyPort,$null,$null)

        if (-not $async.AsyncWaitHandle.WaitOne(5000,$false)) {
            $client.Close()
            return [pscustomobject]@{
                Success = $false
                StatusCode = 0
                StatusLine = "Proxy TCP timeout"
            }
        }

        $client.EndConnect($async)

        $stream = $client.GetStream()
        $stream.ReadTimeout = 7000
        $stream.WriteTimeout = 7000

        $nl = [Environment]::NewLine
        $request =
            "CONNECT " + $TargetHost + ":" + $TargetPort + " HTTP/1.1" + $nl +
            "Host: " + $TargetHost + ":" + $TargetPort + $nl +
            "Proxy-Connection: close" + $nl + $nl

        $bytes = [Text.Encoding]::ASCII.GetBytes($request)
        $stream.Write($bytes,0,$bytes.Length)
        $stream.Flush()

        $reader = New-Object IO.StreamReader($stream,[Text.Encoding]::ASCII,$false,1024,$true)
        $line = $reader.ReadLine()

        $code = 0
        if ($line -match '^HTTP/\d(?:\.\d)?\s+(\d{3})') {
            $code = [int]$Matches[1]
        }

        return [pscustomobject]@{
            Success = ($code -eq 200)
            StatusCode = $code
            StatusLine = [string]$line
        }
    }
    catch {
        return [pscustomobject]@{
            Success = $false
            StatusCode = 0
            StatusLine = $_.Exception.Message
        }
    }
    finally {
        if ($reader) { try { $reader.Dispose() } catch {} }
        if ($client) { try { $client.Close() } catch {} }
    }
}

function Test-ProxyDiscordApi {
    param([Parameter(Mandatory=$true)][string]$ProxyServer)
    $oldTls = [Net.ServicePointManager]::SecurityProtocol
    $response = $null
    $reader = $null
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $statusCode = 0
    try {
        [Net.ServicePointManager]::SecurityProtocol = $oldTls -bor [Net.SecurityProtocolType]::Tls12
        $request = [Net.HttpWebRequest]::Create("https://discord.com/api/v10/gateway")
        $proxyAddress = "http://" + $ProxyServer + ":" + $ProxyPort
        $request.Proxy = New-Object Net.WebProxy($proxyAddress)
        $request.Method = "GET"
        $request.UserAgent = "Pesherkino-Discord-Installer"
        $request.Timeout = 10000
        $request.ReadWriteTimeout = 10000
        $request.AllowAutoRedirect = $false
        $response = $request.GetResponse()
        $statusCode = [int]$response.StatusCode
        $reader = New-Object IO.StreamReader($response.GetResponseStream())
        $payload = $reader.ReadToEnd() | ConvertFrom-Json
        $success = ($statusCode -eq 200 -and [string]$payload.url -match '^wss://gateway\.discord\.gg')
        return [pscustomobject]@{
            Success = $success
            StatusCode = $statusCode
            StatusLine = $(if ($success) { "Discord API HTTP 200" } else { "Unexpected Discord API response" })
            ElapsedMs = [int]$watch.ElapsedMilliseconds
        }
    }
    catch {
        try { $statusCode = [int]$_.Exception.Response.StatusCode } catch {}
        return [pscustomobject]@{
            Success = $false
            StatusCode = $statusCode
            StatusLine = (Protect-ReportText $_.Exception.Message)
            ElapsedMs = [int]$watch.ElapsedMilliseconds
        }
    }
    finally {
        if ($reader) { try { $reader.Dispose() } catch {} }
        if ($response) { try { $response.Close() } catch {} }
        [Net.ServicePointManager]::SecurityProtocol = $oldTls
        $watch.Stop()
    }
}

function Test-PesherkinoProxy {
    param([switch]$Quiet)

    $network = Get-ProxySnapshot -Refresh
    $discord = $network.Discord

    if (-not $discord.Success) {
        if (-not $Quiet) {
            Write-C ("[ERROR] CONNECT discord.com:443 не прошёл: " + $discord.StatusLine) Red
            if ($discord.StatusCode -eq 407) {
                Write-C "[ERROR] Сервер требует Proxy Authentication, а публичный установщик не содержит credentials." Red
            }
        }
        return $false
    }

    $blocked = $network.Blocked

    if ($blocked.StatusCode -ne 403) {
        if (-not $Quiet) {
            if ($blocked.Success) { Show-ActionError "Прокси разрешает example.com." "Проверьте FilterDefaultDeny Yes и список разрешённых доменов Tinyproxy." }
            else { Show-ActionError ("Запрет посторонних сайтов не подтверждён: " + $blocked.StatusLine) "Повторите проверку соединения. Для подтверждения запрета ожидается HTTP 403 от прокси." }
        }
        return $false
    }

    if (-not $Quiet) {
        Write-C "[OK] CONNECT discord.com:443 проходит." Green
        Write-C ("[OK] Посторонний example.com заблокирован (" + $blocked.StatusCode + ").") Green
    }

    return $true
}

function Download-Drover {
    param([Parameter(Mandatory=$true)][string]$WorkDir)

    $headers = @{
        "User-Agent" = "Pesherkino-Discord-Installer"
        "Accept" = "application/vnd.github+json"
    }

    Write-C "[*] Получаю последний релиз Discord Drover..." Cyan
    $release = Invoke-RestMethod -Uri $ReleaseApi -Headers $headers

    $asset = $release.assets |
        Where-Object { $_.name -like "*.zip" } |
        Select-Object -First 1

    if (-not $asset) { throw "В latest release Discord Drover не найден ZIP-файл." }

    Write-C ("[*] Discord Drover: " + $release.tag_name) Cyan

    $zip = Join-Path $WorkDir $asset.name
    Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $zip -Headers $headers -UseBasicParsing

    if ($asset.digest -and ([string]$asset.digest).StartsWith("sha256:")) {
        $expected = ([string]$asset.digest).Substring(7).ToLowerInvariant()
        $actual = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant()

        if ($actual -ne $expected) { throw "SHA256 скачанного Discord Drover не совпадает." }
        Write-C "[OK] SHA256 релиза проверен." Green
    }

    $extractDir = Join-Path $WorkDir "drover"
    Expand-Archive -Path $zip -DestinationPath $extractDir -Force

    $dll = Get-ChildItem -Path $extractDir -Recurse -File -Filter "version.dll" |
        Select-Object -First 1

    if (-not $dll) { throw "В архиве Discord Drover не найден version.dll." }

    $packet = Get-ChildItem -Path $extractDir -Recurse -File -Filter "drover-packet.bin" |
        Select-Object -First 1

    return @{
        Version = $release.tag_name
        Dll = $dll.FullName
        Packet = $(if ($packet) { $packet.FullName } else { $null })
    }
}

function Save-LocalCopy {
    try {
        New-Item -ItemType Directory -Path $LocalDir -Force | Out-Null
        if ($PSCommandPath -and (Test-Path $PSCommandPath)) {
            Copy-Item -Path $PSCommandPath -Destination (Join-Path $LocalDir "Pesherkino-Discord.ps1") -Force
        }
    }
    catch {}
}


function Save-DiscordEngine {
    param([ValidateSet("drover","droute")][string]$Engine)
    New-Item -ItemType Directory -Path $EngineConfigDir -Force | Out-Null
    $payload = [pscustomobject]@{ engine = $Engine; updatedAt = [DateTimeOffset]::Now.ToString("o") } | ConvertTo-Json
    [IO.File]::WriteAllText($EngineConfigFile,$payload,[Text.Encoding]::UTF8)
    $script:Engine = $Engine
    $script:ProxySnapshot = $null
    $script:DrouteProxySnapshot = $null
}

function Test-Socks5Connect {
    param(
        [Parameter(Mandatory=$true)][string]$ProxyServer,
        [Parameter(Mandatory=$true)][string]$TargetHost,
        [int]$TargetPort = 443
    )
    $client = $null
    $tlsStream = $null
    try {
        $client = New-Object System.Net.Sockets.TcpClient
        $async = $client.BeginConnect($ProxyServer,$DrouteProxyPort,$null,$null)
        if (-not $async.AsyncWaitHandle.WaitOne(5000,$false)) {
            return [pscustomobject]@{ Success=$false; ReplyCode=-1; StatusCode=0; StatusLine="SOCKS5 TCP timeout" }
        }
        $client.EndConnect($async)
        $stream = $client.GetStream()
        $stream.ReadTimeout = 5000
        $stream.WriteTimeout = 5000

        # SOCKS5 greeting: version 5, one method, no authentication.
        [byte[]]$hello = @(5,1,0)
        $stream.Write($hello,0,$hello.Length)
        $version = $stream.ReadByte()
        $method = $stream.ReadByte()
        if ($version -ne 5 -or $method -ne 0) {
            return [pscustomobject]@{ Success=$false; ReplyCode=-1; StatusCode=0; StatusLine=("SOCKS5 auth negotiation failed (v={0}, method={1})" -f $version,$method) }
        }

        # Weave resolves destinations on the client and sends IPv4 addresses to SOCKS5.
        # Probe the same wire format so domain ACLs are tested against the actual Droute path.
        $resolved = [Net.Dns]::GetHostAddresses($TargetHost) |
            Where-Object { $_.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetwork } |
            Select-Object -First 1
        if(-not $resolved){throw "No IPv4 address resolved for $TargetHost."}
        $ipBytes = $resolved.GetAddressBytes()
        $portBytes = [BitConverter]::GetBytes([Net.IPAddress]::HostToNetworkOrder([int16]$TargetPort))
        [byte[]]$request = @([byte]5,[byte]1,[byte]0,[byte]1) + $ipBytes + @($portBytes[0],$portBytes[1])
        $stream.Write($request,0,$request.Length)

        $ver = $stream.ReadByte()
        $reply = $stream.ReadByte()
        $reserved = $stream.ReadByte()
        $addressType = $stream.ReadByte()
        if ($ver -lt 0 -or $reply -lt 0 -or $addressType -lt 0) { throw "SOCKS5 server closed the connection during CONNECT." }
        switch ($addressType) {
            1 { for($i=0;$i -lt 4;$i++){ if($stream.ReadByte() -lt 0){throw "Incomplete SOCKS5 IPv4 response."} } }
            3 { $length=$stream.ReadByte(); for($i=0;$i -lt $length;$i++){ if($stream.ReadByte() -lt 0){throw "Incomplete SOCKS5 domain response."} } }
            4 { for($i=0;$i -lt 16;$i++){ if($stream.ReadByte() -lt 0){throw "Incomplete SOCKS5 IPv6 response."} } }
            default { throw "Unknown SOCKS5 address type: $addressType" }
        }
        $null = $stream.ReadByte(); $null = $stream.ReadByte()

        if($ver -ne 5 -or $reply -ne 0) {
            return [pscustomobject]@{
                Success=$false; ReplyCode=[int]$reply; StatusCode=[int]$reply
                TlsSuccess=$false; StatusLine=("SOCKS5 CONNECT reply={0}" -f $reply)
            }
        }

        # Complete TLS using the requested hostname as SNI. This is required
        # for servers that enforce the Discord allowlist at the TLS layer.
        $tlsStream = New-Object System.Net.Security.SslStream($stream,$false)
        $tlsStream.AuthenticateAsClient($TargetHost)
        return [pscustomobject]@{
            Success=$true; ReplyCode=0; StatusCode=200; TlsSuccess=$true
            StatusLine=("SOCKS5 CONNECT + TLS SNI OK: {0}" -f $TargetHost)
        }
    }
    catch {
        return [pscustomobject]@{
            Success=$false; ReplyCode=$(if($null -ne $reply){[int]$reply}else{-1})
            StatusCode=0; TlsSuccess=$false
            StatusLine=(Protect-ReportText $_.Exception.Message)
        }
    }
    finally {
        if($tlsStream){try{$tlsStream.Dispose()}catch{}}
        if($client){try{$client.Close()}catch{}}
    }
}

function Test-Socks5UdpAssociate {
    param([Parameter(Mandatory=$true)][string]$ProxyServer)
    $client = $null
    try {
        $client = New-Object System.Net.Sockets.TcpClient
        $async = $client.BeginConnect($ProxyServer,$DrouteProxyPort,$null,$null)
        if (-not $async.AsyncWaitHandle.WaitOne(5000,$false)) { return $false }
        $client.EndConnect($async)
        $stream = $client.GetStream()
        $stream.ReadTimeout = 5000
        $stream.WriteTimeout = 5000
        [byte[]]$hello = @(5,1,0)
        $stream.Write($hello,0,$hello.Length)
        if ($stream.ReadByte() -ne 5 -or $stream.ReadByte() -ne 0) { return $false }
        # UDP ASSOCIATE, wildcard client endpoint.
        [byte[]]$request = @(5,3,0,1,0,0,0,0,0,0)
        $stream.Write($request,0,$request.Length)
        $ver=$stream.ReadByte(); $reply=$stream.ReadByte(); $null=$stream.ReadByte(); $atype=$stream.ReadByte()
        if ($ver -ne 5 -or $reply -ne 0) { return $false }
        switch($atype) {
            1 { for($i=0;$i -lt 4;$i++){if($stream.ReadByte() -lt 0){return $false}} }
            3 { $n=$stream.ReadByte(); for($i=0;$i -lt $n;$i++){if($stream.ReadByte() -lt 0){return $false}} }
            4 { for($i=0;$i -lt 16;$i++){if($stream.ReadByte() -lt 0){return $false}} }
            default { return $false }
        }
        $null=$stream.ReadByte(); $null=$stream.ReadByte()
        return $true
    } catch { return $false }
    finally { if($client){try{$client.Close()}catch{}} }
}

function Get-DrouteProxySnapshot {
    param([switch]$Refresh)
    if (-not $Refresh -and $script:DrouteProxySnapshot -and
        ([DateTime]::UtcNow - $script:DrouteProxySnapshot.CheckedAt).TotalSeconds -lt 30) {
        return $script:DrouteProxySnapshot
    }
    $candidates = @()
    foreach($hostName in $DrouteProxyServers) {
        $watch = [Diagnostics.Stopwatch]::StartNew()
        $discord = Test-Socks5Connect -ProxyServer $hostName -TargetHost "discord.com" -TargetPort 443
        $blocked = Test-Socks5Connect -ProxyServer $hostName -TargetHost "example.com" -TargetPort 443
        $udp = Test-Socks5UdpAssociate -ProxyServer $hostName
        $watch.Stop()
        $blockedByAcl = ($blocked.ReplyCode -eq 2) -or ($blocked.ReplyCode -eq 0 -and -not $blocked.TlsSuccess)
        $valid = $discord.Success -and $blockedByAcl -and $udp
        $detail = if(-not $discord.Success) { $discord.StatusLine }
            elseif(-not $blockedByAcl) { "Whitelist check failed: example.com passed SOCKS5/TLS" }
            elseif(-not $udp) { "SOCKS5 UDP ASSOCIATE is unavailable (voice / screen share may fail)" }
            else { "Discord TCP + TLS SNI allowed; example.com denied; UDP ASSOCIATE negotiated (relay traffic not yet verified)" }
        $candidates += [pscustomobject]@{
            Host=$hostName; Uri=("socks5://{0}:{1}" -f $hostName,$DrouteProxyPort)
            Success=[bool]$valid; LatencyMs=[int]$watch.ElapsedMilliseconds
            Discord=$discord
            Blocked=[pscustomobject]@{
                Success=[bool]$blockedByAcl
                StatusCode=$(if($blockedByAcl){403}else{$blocked.ReplyCode})
                StatusLine=$blocked.StatusLine
            }
            UdpAvailable=[bool]$udp; Detail=$detail
        }
    }
    $selected = $null
    if($script:ManualDrouteProxyHost) {
        $selected = $candidates | Where-Object { $_.Success -and $_.Host -eq $script:ManualDrouteProxyHost } | Select-Object -First 1
    }
    if(-not $selected) {
        $script:ManualDrouteProxyHost = $null
        $selected = $candidates | Where-Object { $_.Success } | Sort-Object LatencyMs | Select-Object -First 1
    }
    $script:DrouteProxyCandidates = $candidates
    if($selected) {
        $script:ProxyHost=$selected.Host; $script:ProxyUri=$selected.Uri
        $state="SOCKS5 · $($selected.Host):$DrouteProxyPort · $($selected.LatencyMs) мс"
        $color=[ConsoleColor]::Green
    } else {
        $script:ProxyHost=if($DrouteProxyServers.Count -gt 0){$DrouteProxyServers[0]}else{"не задан"}
        $script:ProxyUri="socks5://$($script:ProxyHost):$DrouteProxyPort"
        $state="Нет подходящего SOCKS5 endpoint"
        $color=[ConsoleColor]::Red
    }
    $first=$candidates | Select-Object -First 1
    $script:ProxySnapshot=[pscustomobject]@{
        CheckedAt=[DateTime]::UtcNow; Candidates=$candidates
        SelectedHost=$(if($selected){$selected.Host}else{$null})
        SelectedLatencyMs=$(if($selected){$selected.LatencyMs}else{0})
        Discord=$(if($selected){$selected.Discord}elseif($first){$first.Discord}else{@{Success=$false;StatusCode=0;StatusLine="No SOCKS5 endpoint configured"}})
        Blocked=$(if($selected){$selected.Blocked}elseif($first){$first.Blocked}else{@{Success=$false;StatusCode=0;StatusLine="No SOCKS5 endpoint configured"}})
        UdpAvailable=[bool]($selected -and $selected.UdpAvailable)
        State=$state; Color=$color
    }
    $script:DrouteProxySnapshot=$script:ProxySnapshot
    $script:ProxyCandidates=$candidates
    return $script:ProxySnapshot
}

function Get-DrouteState {
    param([string]$Dir)
    $required=@("version.dll","droute.dll","weave_proxy.dll")
    $present=0
    foreach($name in $required){if(Test-Path -LiteralPath (Join-Path $Dir $name) -PathType Leaf){$present++}}
    if($present -eq $required.Count){return "Pesherkino"}
    if($present -gt 0){return "Partial"}
    return "NotInstalled"
}

function Remove-DroverConfigOnly {
    param([string[]]$Dirs)
    foreach($dir in $Dirs) {
        foreach($name in @("drover.ini","drover-packet.bin")) {
            Remove-Item -LiteralPath (Join-Path $dir $name) -Force -ErrorAction SilentlyContinue
        }
    }
}

function Remove-DroverArtifactsAfterDroute {
    param([string[]]$Dirs)
    foreach($dir in $Dirs) {
        $state=Get-DrouteState -Dir $dir
        $iniPath=Join-Path $dir "drover.ini"
        if($state -eq "Pesherkino") {
            Remove-Item -LiteralPath $iniPath -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath (Join-Path $dir "drover-packet.bin") -Force -ErrorAction SilentlyContinue
            continue
        }
        if(Test-Path -LiteralPath $iniPath -PathType Leaf) {
            $owned=$false
            try {
                $ini=Get-Content -LiteralPath $iniPath -Raw
                foreach($hostName in @($ProxyServers)+@($ProxyFallbackIps)) {
                    if($ini -match [regex]::Escape($hostName)){$owned=$true;break}
                }
            } catch {}
            if($owned) {
                foreach($name in @("drover.ini","version.dll","drover-packet.bin")) {
                    Remove-Item -LiteralPath (Join-Path $dir $name) -Force -ErrorAction SilentlyContinue
                }
            }
        }
    }
}



function Remove-DroverArtifacts {
    param([string[]]$Dirs)
    foreach($dir in $Dirs) {
        $iniPath=Join-Path $dir "drover.ini"
        $packetPath=Join-Path $dir "drover-packet.bin"

        # drover-packet.bin is a Drover-specific companion marker. It lets
        # cleanup recover from a partially removed install where drover.ini
        # is already missing. A lone version.dll is deliberately not enough:
        # other Discord mods can use that filename too.
        $owned=Test-Path -LiteralPath $packetPath -PathType Leaf
        if(-not $owned -and (Test-Path -LiteralPath $iniPath -PathType Leaf)) {
            try {
                $ini=Get-Content -LiteralPath $iniPath -Raw -ErrorAction Stop
                foreach($hostName in @($ProxyServers)+@($ProxyFallbackIps)) {
                    if($ini -match [regex]::Escape($hostName)){ $owned=$true; break }
                }
            } catch {}
        }
        if(-not $owned){continue}

        foreach($name in @("drover.ini","version.dll","drover-packet.bin")) {
            $file=Join-Path $dir $name
            if(Test-Path -LiteralPath $file -PathType Leaf) {
                Remove-Item -LiteralPath $file -Force -ErrorAction Stop
            }
        }
        Write-C ("[OK] Компоненты Drover удалены: {0}" -f $dir) Green
    }
}

function Remove-DrouteInstallation {
    param([string[]]$Roots)

    # droute.dll / weave_proxy.dll однозначно указывают на Droute.
    # Один version.dll неоднозначен: его использует и Drover, поэтому
    # не считаем его доказательством Droute и не удаляем вслепую.
    $discordDirs=@(Get-DiscordDirs)
    $drouteDirs=@(
        foreach($dir in $discordDirs) {
            $drouteDll=Test-Path -LiteralPath (Join-Path $dir "droute.dll") -PathType Leaf
            $weaveDll=Test-Path -LiteralPath (Join-Path $dir "weave_proxy.dll") -PathType Leaf
            if($drouteDll -or $weaveDll){$dir}
        }
    )

    if($drouteDirs.Count -eq 0) {
        # Droute не установлен либо остался только неоднозначный version.dll.
        # При установке Drover он будет заменён штатным файлом Drover.
        return $true
    }

    $installer=Join-Path $DrouteLocalDir "droute.exe"
    $installerAvailable=Test-Path -LiteralPath $installer -PathType Leaf

    if($installerAvailable) {
        foreach($root in @($Roots)) {
            if([string]::IsNullOrWhiteSpace([string]$root)){continue}
            $rootPath=[IO.Path]::GetFullPath([string]$root).TrimEnd('\') + '\'
            $hasDrouteInRoot=$false
            foreach($dir in $drouteDirs) {
                $dirPath=[IO.Path]::GetFullPath([string]$dir)
                if($dirPath.Equals($rootPath.TrimEnd('\'),[StringComparison]::OrdinalIgnoreCase) -or
                   $dirPath.StartsWith($rootPath,[StringComparison]::OrdinalIgnoreCase)) {
                    $hasDrouteInRoot=$true
                    break
                }
            }
            # Не вызываем uninstall для Discord-каталогов, где Droute нет:
            # некоторые версии установщика считают это ошибкой.
            if(-not $hasDrouteInRoot){continue}

            try {
                $nativeArgs=@('--uninstall','--path',[string]$root)
                $argumentLine=($nativeArgs | ForEach-Object { ConvertTo-NativeArgument -Value ([string]$_) }) -join ' '
                $process=Start-Process -FilePath $installer -ArgumentList $argumentLine -Wait -PassThru -NoNewWindow -ErrorAction Stop
                if($null -eq $process) {
                    Write-C ("[!] Не удалось получить результат штатного удаления Droute из {0}. Перехожу к очистке подтверждённых файлов." -f $root) Yellow
                }
                elseif([int]$process.ExitCode -ne 0) {
                    Write-C ("[!] Штатное удаление Droute из {0} завершилось с кодом {1}. Проверяю и очищаю остатки." -f $root,[int]$process.ExitCode) Yellow
                }
            } catch {
                Write-C ("[!] Штатное удаление Droute из {0} не выполнено: {1}. Перехожу к очистке подтверждённых файлов." -f $root,$_.Exception.Message) Yellow
            }
        }
    }
    else {
        Write-C "[!] Локальный droute.exe отсутствует. Выполняю безопасную очистку подтверждённых файлов Droute." Yellow
    }

    # Recovery для прерванной/повреждённой установки: удаляем только каталоги,
    # в которых до очистки были найдены droute.dll или weave_proxy.dll.
    # version.dll удаляется только вместе с таким подтверждённым набором.
    foreach($dir in $drouteDirs) {
        foreach($name in @("version.dll","droute.dll","weave_proxy.dll")) {
            $file=Join-Path $dir $name
            if(Test-Path -LiteralPath $file -PathType Leaf) {
                Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue
            }
        }
    }

    # Не продолжаем установку другого ядра, если Droute-компоненты остались.
    $remaining=@(
        foreach($dir in @(Get-DiscordDirs)) {
            foreach($name in @("droute.dll","weave_proxy.dll")) {
                $file=Join-Path $dir $name
                if(Test-Path -LiteralPath $file -PathType Leaf){$file}
            }
        }
    )
    if($remaining.Count -gt 0) {
        throw ("Не удалось полностью очистить остатки Droute: " + ($remaining -join ", "))
    }

    Write-C ("[OK] Остатки Droute очищены в каталогах: {0}" -f $drouteDirs.Count) Green
    return $true
}

function Deploy-Droute {
    param(
        [ValidateSet("Install","Repair")][string]$Mode,
        [switch]$ContinueInstallation
    )
    if(-not $ContinueInstallation){Show-Header}
    if([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT -or -not [Environment]::Is64BitOperatingSystem) {
        throw "Droute поддерживается только на 64-битной Windows."
    }
    $dirs=@(Get-DiscordDirs)
    if($dirs.Count -eq 0) {
        Write-C "[*] Discord не найден. Сначала устанавливаю приложение." Cyan
        if(-not (Install-DiscordApplication)){return $false}
        $dirs=@(Get-DiscordDirs)
    }
    if($dirs.Count -eq 0){throw "Не удалось найти папку Discord после установки."}

    $null = Invoke-NetherusDnsRepair
    Write-InstallStage 1 5 "Проверка SOCKS5 endpoint"
    $network=Get-DrouteProxySnapshot -Refresh
    if(-not $network.SelectedHost) {
        foreach($candidate in $script:DrouteProxyCandidates){Write-C ("[!] {0}: {1}" -f $candidate.Host,$candidate.Detail) Yellow}
        throw "Нет доступного SOCKS5 endpoint на порту 4444."
    }
    Write-C ("[OK] SOCKS5 выбран: {0}:{1} ({2} мс)" -f $network.SelectedHost,$DrouteProxyPort,$network.SelectedLatencyMs) Green

    $work=Join-Path ([IO.Path]::GetTempPath()) ("pesherkino-droute-"+[Guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Path $work -Force | Out-Null
    try {
        Write-InstallStage 2 5 "Загрузка Droute"
        $headers=@{"User-Agent"="Pesherkino-Discord-Installer";"Accept"="application/vnd.github+json"}
        $release=Invoke-RestMethod -Uri $DrouteReleaseApi -Headers $headers
        $asset=$release.assets | Where-Object {$_.name -eq "droute.zip"} | Select-Object -First 1
        if(-not $asset){throw "В последнем релизе Droute не найден droute.zip."}
        $zip=Join-Path $work "droute.zip"
        Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $zip -Headers $headers -UseBasicParsing
        if($asset.digest -and ([string]$asset.digest).StartsWith("sha256:")) {
            $expected=([string]$asset.digest).Substring(7).ToLowerInvariant()
            $actual=(Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant()
            if($actual -ne $expected){throw "SHA256 архива Droute не совпадает с GitHub Release."}
        }
        $extract=Join-Path $work "extract"
        Expand-Archive -LiteralPath $zip -DestinationPath $extract -Force
        $installer=Get-ChildItem -LiteralPath $extract -Recurse -File -Filter "droute.exe" | Select-Object -First 1
        if(-not $installer){throw "В архиве Droute не найден droute.exe."}

        Write-InstallStage 3 5 "Остановка Discord и удаление предыдущего ядра"
        Stop-Discord
        $roots=@(Get-DiscordBaseDirs | Select-Object -Unique)
        if($roots.Count -eq 0){throw "Не удалось определить корневые каталоги Discord."}

        New-Item -ItemType Directory -Path $DrouteLocalDir -Force | Out-Null
        Copy-Item -LiteralPath $installer.FullName -Destination (Join-Path $DrouteLocalDir "droute.exe") -Force
        $localInstaller=Join-Path $DrouteLocalDir "droute.exe"

        Write-InstallStage 4 5 "Установка Droute в Discord"
        foreach($root in $roots) {
            # Start-Process returns the actual process exit code reliably in both
            # Windows PowerShell 5.1 and PowerShell 7. A stale/null LASTEXITCODE
            # must not turn a successful Droute installation into a false error.
            $nativeArgs=@('--install','--path',[string]$root,'--host',[string]$network.SelectedHost,'--port',[string]$DrouteProxyPort)
            $argumentLine=($nativeArgs | ForEach-Object { ConvertTo-NativeArgument -Value ([string]$_) }) -join ' '
            $process=Start-Process -FilePath $localInstaller -ArgumentList $argumentLine -Wait -PassThru -NoNewWindow -ErrorAction Stop
            if($null -eq $process) {
                throw "Не удалось получить результат запуска установщика Droute для $root."
            }
            $exitCode=[int]$process.ExitCode
            if($exitCode -ne 0) {
                throw "Установка Droute завершилась с кодом $exitCode для $root."
            }
        }
        # Droute also uses version.dll. Keep the Droute file set in active folders,
        # but remove stale Drover files from old app-* folders.
        Remove-DroverArtifactsAfterDroute -Dirs $dirs
        foreach($dir in @(Get-ActiveDiscordDirs)) {
            if((Get-DrouteState -Dir $dir) -ne "Pesherkino") {
                throw "Проверка после установки Droute не пройдена: $dir"
            }
        }
        Save-DiscordEngine -Engine "droute"
        Write-InstallStage 5 5 "Готово"
        Write-C ("[OK] Droute установлен. SOCKS5: {0}:{1}" -f $network.SelectedHost,$DrouteProxyPort) Green
        Write-C "UDP ASSOCIATE согласован; фактическую передачу голосового UDP нужно отдельно проверить тестовым звонком." Gray
        return $true
    } catch {
        Show-ActionError -ErrorRecord $_ "Проверьте доступность SOCKS5 :4444, UDP relay и сохраните диагностический отчёт."
        return $false
    } finally { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
}

function Test-InstalledDiscordEngine {
    param([switch]$Startup)
    if ($Startup) { $script:InstalledEngineState = "Checking" }
    Show-Header
    Write-C "Проверяю файлы установленного ядра Discord..." Cyan

    # Discord keeps several app-* versions during updates. Inspect only the
    # numerically newest app folder in each installation root so stale files
    # from an older version cannot affect engine detection.
    $allDirs = @(Get-ActiveDiscordDirs)
    $dirs = New-Object System.Collections.Generic.List[string]
    $appGroups = @{}
    foreach ($dir in $allDirs) {
        $leaf = Split-Path -Leaf $dir
        if ($leaf -match '^app-(\d+(?:\.\d+)+)$') {
            $root = Split-Path -Parent $dir
            if (-not $appGroups.ContainsKey($root)) {
                $appGroups[$root] = New-Object System.Collections.Generic.List[object]
            }
            try {
                $version = [version]$Matches[1]
                $appGroups[$root].Add([pscustomobject]@{ Path=$dir; Version=$version })
            } catch {
                Write-C ("[!] Пропускаю папку с некорректной версией: " + $dir) Yellow
            }
        }
        else {
            Add-UniquePath -List $dirs -Path $dir
        }
    }

    foreach ($root in $appGroups.Keys) {
        $latest = $appGroups[$root] | Sort-Object Version -Descending | Select-Object -First 1
        if ($latest) {
            Add-UniquePath -List $dirs -Path $latest.Path
            Write-C ("[*] Проверяю актуальную версию Discord: app-{0}" -f $latest.Version) Gray
        }
    }

    if ($dirs.Count -eq 0) {
        $script:InstalledEngineState = "NotInstalled"
        Write-C "Discord не найден: ядро Discord Fix не установлено. Настройка ядра не изменена." Yellow
        return
    }

    $drouteDirs = New-Object System.Collections.Generic.List[string]
    $droverDirs = New-Object System.Collections.Generic.List[string]
    $partialDirs = New-Object System.Collections.Generic.List[string]

    foreach ($dir in $dirs) {
        $hasDrouteDll = Test-Path -LiteralPath (Join-Path $dir "droute.dll") -PathType Leaf
        $hasWeaveDll = Test-Path -LiteralPath (Join-Path $dir "weave_proxy.dll") -PathType Leaf
        $hasDroverPacket = Test-Path -LiteralPath (Join-Path $dir "drover-packet.bin") -PathType Leaf
        $iniPath = Join-Path $dir "drover.ini"
        $hasOwnedDroverIni = $false

        if (Test-Path -LiteralPath $iniPath -PathType Leaf) {
            try {
                $ini = Get-Content -LiteralPath $iniPath -Raw -ErrorAction Stop
                foreach ($hostName in (@($ProxyServers) + @($ProxyFallbackIps))) {
                    if ($ini -match [regex]::Escape($hostName)) {
                        $hasOwnedDroverIni = $true
                        break
                    }
                }
            } catch {}
        }

        $isDroute = $hasDrouteDll -and $hasWeaveDll
        $isDrover = $hasDroverPacket -or $hasOwnedDroverIni

        # A complete Droute installation is authoritative in the current app
        # folder. Drover markers can remain after an interrupted engine switch;
        # they must not make a healthy Droute install look ambiguous.
        if ($isDroute) {
            $drouteDirs.Add($dir)
            if ($isDrover) {
                Write-C ("[!] В актуальной папке найдены устаревшие маркеры Drover; приоритет у полного набора Droute: {0}" -f $dir) Yellow
            }
        }
        elseif ($isDrover) {
            $droverDirs.Add($dir)
        }
        elseif ($hasDrouteDll -or $hasWeaveDll -or
            (Test-Path -LiteralPath $iniPath -PathType Leaf) -or
            $hasDroverPacket) {
            $partialDirs.Add($dir)
        }
    }

    foreach ($dir in $drouteDirs) { Write-C ("[Droute] " + $dir) Green }
    foreach ($dir in $droverDirs) { Write-C ("[Drover] " + $dir) Green }
    foreach ($dir in $partialDirs) { Write-C ("[Неоднозначно] " + $dir) Yellow }

    if ($drouteDirs.Count -eq 0 -and $droverDirs.Count -eq 0 -and $partialDirs.Count -eq 0) {
        $script:InstalledEngineState = "NotInstalled"
        Write-C "Ядро Discord Fix не установлено. Можно выбрать «Настроить подключение» в главном меню." Yellow
        return
    }

    if ($partialDirs.Count -gt 0 -or
        ($drouteDirs.Count -gt 0 -and $droverDirs.Count -gt 0)) {
        $script:InstalledEngineState = "Partial"
        Write-C "Не удалось однозначно определить одно установленное ядро. Настройка не изменена." Yellow
        Write-C "Проверьте установку или сохраните диагностический отчёт для поддержки." Gray
        return
    }

    $detected = if ($drouteDirs.Count -gt 0) { "droute" } else { "drover" }
    $script:InstalledEngineState = "Installed"
    $previous = $script:Engine
    if ($previous -ne $detected) {
        Save-DiscordEngine -Engine $detected
        if ($detected -eq "droute") {
            $script:ProxyHost = $DrouteProxyServers[0]
            $script:ProxyUri = "socks5://" + $script:ProxyHost + ":" + $DrouteProxyPort
        }
        else {
            $script:ProxyHost = $ProxyServers[0]
            $script:ProxyUri = "http://" + $script:ProxyHost + ":" + $ProxyPort
        }
        Write-C ("[OK] Настройка исправлена: {0} → {1}." -f $previous.ToUpperInvariant(),$detected.ToUpperInvariant()) Green
    }
    else {
        Write-C ("[OK] Обнаружено установленное ядро: " + $detected.ToUpperInvariant() + ". Настройка уже корректна.") Green
    }

    Show-Header
    Write-C ("Текущее ядро Discord Fix: " + $(if ($detected -eq "droute") { "Droute · SOCKS5" } else { "Drover · HTTP" })) Green
}

function Select-DiscordEngine {
    Show-Header
    Write-C ("Текущее ядро: " + $script:Engine.ToUpperInvariant()) Cyan
    Write-Host ""
    Write-C "1. Drover — HTTP proxy :5555 (по умолчанию)" White
    Write-C "2. Droute — SOCKS5 :4444 (нужен UDP ASSOCIATE)" White
    $choice=Read-Host "Выберите ядро"
    if($choice -notin @("1","2")){Write-C "Выбор отменён." Gray;return}
    $next=if($choice -eq "1"){"drover"}else{"droute"}
    if($next -eq $script:Engine){Write-C "Это ядро уже выбрано." Gray;return}
    if((Read-Host "Переключить ядро и переустановить компоненты? (ДА)") -ine "ДА"){return}

    $previous=$script:Engine
    $script:Engine=$next
    $ok=$false
    if($next -eq "droute"){$ok=Deploy-Droute -Mode Repair}
    else{$ok=Deploy-Drover -Mode Repair}
    if(-not $ok){$script:Engine=$previous;return}
    Save-DiscordEngine -Engine $next
}


function Deploy-Drover {
    param(
        [ValidateSet("Install","Repair")]
        [string]$Mode,
        [switch]$ContinueInstallation
    )

    if ($script:Engine -eq "droute") { return (Deploy-Droute -Mode $Mode -ContinueInstallation:$ContinueInstallation) }
    if (-not $ContinueInstallation) { Show-Header }

    $newDiscord = $false
    $combined = [bool]$ContinueInstallation
    $dirs = @(Get-DiscordDirs)
    if ($dirs.Count -eq 0 -and $Mode -eq "Install") {
        Write-C "[*] Discord не найден. Сначала устанавливаю приложение." Cyan
        if (-not (Install-DiscordApplication)) { return $false }
        $newDiscord = $true
        $combined = $true
        $dirs = @(Get-DiscordDirs)
    }

    $steps = if ($combined) { 7 } else { 4 }
    $offset = if ($combined) { 3 } else { 0 }
    Write-InstallStage (1 + $offset) $steps "Проверка подключения и DNS"
    $null = Invoke-NetherusDnsRepair
    if (-not (Test-PesherkinoProxy)) {
        Add-DiagnosticError -Message ("Прокси-проверка не пройдена. Подробности LastDiagnostic: " + (($script:LastDiagnostic | ForEach-Object { "$($_.Name): success=$($_.Good); code=$($_.Code); detail=$($_.Detail)" }) -join " | ")) -Context "Установка/восстановление Discord остановлена: прокси недоступен"
        Write-Host ""
        Write-C "Поддержка: @pesherkino_support" Yellow
        if (-not $script:AutoUploadAttempted) { $script:AutoUploadAttempted = $true; Send-DiagnosticReport -Reason "Прокси недоступен" | Out-Null }
        return $false
    }

    if ($dirs.Count -eq 0) {
        Add-DiagnosticError -Message "Discord Stable / PTB / Canary не найден. Проверены стандартные пути, реестр Windows и Discord URI registration." -Context "Установка или восстановление Discord не может продолжиться"
        Write-Host ""
        Write-C "[ERROR] Discord Stable / PTB / Canary не найден." Red
        Write-C "Проверены стандартные пути, реестр Windows и Discord URI registration." DarkGray
        Write-C "Выберите «Установить Discord» в меню." Yellow
        if (-not $script:AutoUploadAttempted) { $script:AutoUploadAttempted = $true; Send-DiagnosticReport -Reason "Discord не найден" | Out-Null }
        return $false
    }

    Write-Host ""
    Write-C ("[*] Найдено папок Discord: " + $dirs.Count) Cyan

    foreach ($dir in $dirs) {
        $state = Get-DroverState -Dir $dir

        switch ($state) {
            "Pesherkino"        { Write-C ("[Pesherkino] " + $dir) Green }
            "OtherDrover"       { Write-C ("[Другой Drover -> будет заменён] " + $dir) Yellow }
            "Partial"           { Write-C ("[Неполная установка -> будет исправлена] " + $dir) Yellow }
            "PesherkinoPartial" { Write-C ("[Pesherkino неполный -> будет исправлен] " + $dir) Yellow }
            default             { Write-C ("[Новая установка] " + $dir) DarkGray }
        }
    }

    Stop-Discord
    $work = Join-Path ([IO.Path]::GetTempPath()) ("pesherkino-drover-" + [Guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Path $work -Force | Out-Null

    try {
        Write-InstallStage (2 + $offset) $steps "Загрузка компонентов подключения"
        $files = Download-Drover -WorkDir $work
        $roots = @(Get-DiscordBaseDirs | Select-Object -Unique)
        Remove-DrouteInstallation -Roots $roots | Out-Null
        Write-InstallStage (3 + $offset) $steps "Настройка подключения"
        $ini = "[drover]" + [Environment]::NewLine + "proxy = " + $ProxyUri + [Environment]::NewLine
        $count = 0

        foreach ($dir in $dirs) {
            Write-C ("[*] " + $dir) Cyan

            [IO.File]::WriteAllText(
                (Join-Path $dir "drover.ini"),
                $ini,
                [Text.Encoding]::ASCII
            )

            Copy-Item -Path $files.Dll -Destination (Join-Path $dir "version.dll") -Force

            $packetPath = Join-Path $dir "drover-packet.bin"

            if ($files.Packet) {
                Copy-Item -Path $files.Packet -Destination $packetPath -Force
            }
            elseif (Test-Path $packetPath) {
                Remove-Item -LiteralPath $packetPath -Force -ErrorAction SilentlyContinue
            }

            $count++
        }

        Save-LocalCopy

        Write-Host ""
        if ($Mode -eq "Repair") {
            Write-C "[OK] Подключение восстановлено." Green
        }
        else {
            Write-C "[OK] Подключение Pesherkino настроено." Green
        }

        Save-DiscordEngine -Engine "drover"
        Write-C ("[OK] Версия компонентов подключения: " + $files.Version) Green
        Write-C ("[OK] Обработано папок Discord: " + $count) Green
        Write-Host ""
        Write-InstallStage $steps $steps "Готово. Discord готов к запуску"
        Write-C "Откройте Discord обычным способом или основным действием в меню." White
        if ($newDiscord) {
            try { Start-DiscordForLogin }
            catch { Show-ActionError -ErrorRecord $_ "Запустите Discord вручную или выберите «Восстановить подключение»." }
        }
        return $true
    }
    catch {
        Write-Host ""
        Show-ActionError -ErrorRecord $_
        return $false
    }
    finally {
        Remove-Item -Path $work -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Uninstall-PesherkinoDiscord {
    Show-Header
    Write-C "Будут удалены компоненты и настройки Drover и Droute." Yellow
    Write-C "Сам Discord останется установленным." White
    if((Read-Host "Для подтверждения введите ДА") -ine "ДА") {
        Write-C "Удаление отменено." Gray
        return
    }

    $dirs=@(Get-DiscordDirs)
    if($dirs.Count -eq 0){Write-C "Папки Discord не найдены. Удалять нечего." Yellow;return}
    Stop-Discord

    try {
        $roots=@(Get-DiscordBaseDirs | Select-Object -Unique)

        # Remove both engines regardless of the currently selected engine.
        # Droute is detected by its companion DLLs; Drover by its own ini
        # containing one of this installer's configured proxy endpoints.
        Write-C "[1/4] Удаление компонентов Droute..." Cyan
        Remove-DrouteInstallation -Roots $roots | Out-Null

        Write-C "[2/4] Удаление компонентов Drover..." Cyan
        Remove-DroverArtifacts -Dirs $dirs

        # Remove only Pesherkino-owned local installer/configuration folders.
        Write-C "[3/4] Удаление локальных настроек Pesherkino..." Cyan
        foreach($localPath in @($LocalDir,$DrouteLocalDir,$EngineConfigDir)) {
            if(Test-Path -LiteralPath $localPath -PathType Container) {
                Remove-Item -LiteralPath $localPath -Recurse -Force -ErrorAction Stop
            }
        }
        $script:Engine="drover"

        # Verify that neither supported engine remains in the Discord folders.
        $remainingDroute=@(
            foreach($dir in @(Get-DiscordDirs)) {
                foreach($name in @("droute.dll","weave_proxy.dll")) {
                    $file=Join-Path $dir $name
                    if(Test-Path -LiteralPath $file -PathType Leaf){$file}
                }
            }
        )
        if($remainingDroute.Count -gt 0) {
            throw ("Остались компоненты Droute: " + ($remainingDroute -join ", "))
        }

        $remainingDrover=@(
            foreach($dir in @(Get-DiscordDirs)) {
                $packetPath=Join-Path $dir "drover-packet.bin"
                if(Test-Path -LiteralPath $packetPath -PathType Leaf) {
                    $packetPath
                    continue
                }
                $iniPath=Join-Path $dir "drover.ini"
                if(-not (Test-Path -LiteralPath $iniPath -PathType Leaf)){continue}
                try {
                    $ini=Get-Content -LiteralPath $iniPath -Raw -ErrorAction Stop
                    foreach($hostName in @($ProxyServers)+@($ProxyFallbackIps)) {
                        if($ini -match [regex]::Escape($hostName)){$iniPath;break}
                    }
                } catch {}
            }
        )
        if($remainingDrover.Count -gt 0) {
            throw ("Остались настройки Drover: " + ($remainingDrover -join ", "))
        }

        Write-C "[4/4] Проверка завершена." Green
        Write-C "[OK] Подключение Pesherkino удалено (Drover и Droute). Сам Discord не затронут." Green
    } catch {
        Show-ActionError -ErrorRecord $_ "Закройте Discord полностью и повторите удаление. Сторонние файлы и сам Discord не удаляются."
    }
}
function Get-ActiveDiscordDirs {
    $groups = @(Get-DiscordDirs) | Group-Object {
        if ((Split-Path -Leaf $_) -like "app-*") { Split-Path -Parent $_ } else { $_ }
    }
    foreach ($group in $groups) {
        $group.Group | Sort-Object {
            try { [version](Split-Path -Leaf $_).Substring(4) } catch { [version]"0.0" }
        } -Descending | Select-Object -First 1
    }
}

function Get-ProxySnapshot {
    param([switch]$Refresh)
    if($script:Engine -eq "droute"){return (Get-DrouteProxySnapshot -Refresh:$Refresh)}
    if (-not $Refresh -and $script:ProxySnapshot -and
        ([DateTime]::UtcNow - $script:ProxySnapshot.CheckedAt).TotalSeconds -lt 30) {
        return $script:ProxySnapshot
    }
    $candidates = @()
    # Сначала проверяются endpoints по доменам. IP-резерв проверяется только,
    # если ни один доменный адрес не прошёл полный набор проверок.
    foreach ($candidateHost in $ProxyServers) {
        $watch = [Diagnostics.Stopwatch]::StartNew()
        $discord = Test-ProxyConnect -TargetHost "discord.com" -ProxyServer $candidateHost
        $api = $null
        $blocked = $null
        if ($discord.Success) {
            $api = Test-ProxyDiscordApi -ProxyServer $candidateHost
            if ($api.Success) {
                $blocked = Test-ProxyConnect -TargetHost "example.com" -ProxyServer $candidateHost
            }
        }
        $valid = ($discord.Success -and $api -and $api.Success -and $blocked -and $blocked.StatusCode -eq 403)
        if (-not $discord.Success) { $detail = $discord.StatusLine }
        elseif (-not $api -or -not $api.Success) { $detail = if ($api) { $api.StatusLine } else { "Discord API не проверен" } }
        elseif (-not $blocked -or $blocked.StatusCode -ne 403) { $detail = "Фильтр example.com не подтвердил HTTP 403" }
        else { $detail = "Все проверки пройдены" }
        $watch.Stop()
        $candidates += [pscustomobject]@{
            Host = $candidateHost
            Uri = "http://" + $candidateHost + ":" + $ProxyPort
            Success = [bool]$valid
            Discord = $discord
            Api = $api
            Blocked = $blocked
            LatencyMs = [int]$watch.ElapsedMilliseconds
            Detail = $detail
        }
    }

    if (@($candidates | Where-Object { $_.Success }).Count -eq 0) {
        Write-C "[Proxy] Доменные endpoints не прошли проверку. Перехожу на резервные IP:5555." Yellow
        foreach ($candidateHost in $ProxyFallbackIps) {
            $watch = [Diagnostics.Stopwatch]::StartNew()
            $discord = Test-ProxyConnect -TargetHost "discord.com" -ProxyServer $candidateHost
            $api = $null
            $blocked = $null
            if ($discord.Success) {
                $api = Test-ProxyDiscordApi -ProxyServer $candidateHost
                if ($api.Success) {
                    $blocked = Test-ProxyConnect -TargetHost "example.com" -ProxyServer $candidateHost
                }
            }
            $valid = ($discord.Success -and $api -and $api.Success -and $blocked -and $blocked.StatusCode -eq 403)
            if (-not $discord.Success) { $detail = $discord.StatusLine }
            elseif (-not $api -or -not $api.Success) { $detail = if ($api) { $api.StatusLine } else { "Discord API не проверен" } }
            elseif (-not $blocked -or $blocked.StatusCode -ne 403) { $detail = "Фильтр example.com не подтвердил HTTP 403" }
            else { $detail = "Все проверки пройдены (резервный IP)" }
            $watch.Stop()
            $candidates += [pscustomobject]@{
                Host = $candidateHost
                Uri = "http://" + $candidateHost + ":" + $ProxyPort
                Success = [bool]$valid
                Discord = $discord
                Api = $api
                Blocked = $blocked
                LatencyMs = [int]$watch.ElapsedMilliseconds
                Detail = $detail
            }
        }
    }
    $selected = $null
    if ($script:ManualProxyHost) { $selected = $candidates | Where-Object { $_.Success -and $_.Host -eq $script:ManualProxyHost } | Select-Object -First 1 }
    if (-not $selected) { $script:ManualProxyHost = $null; $selected = $candidates | Where-Object { $_.Success } | Sort-Object LatencyMs | Select-Object -First 1 }
    $first = $candidates | Select-Object -First 1
    if ($selected) {
        $script:ProxyHost = $selected.Host
        $script:ProxyUri = $selected.Uri
        $state = "Работает · " + $selected.Host + " · " + $selected.LatencyMs + " мс"
        $color = [ConsoleColor]::Green
        $discordResult = $selected.Discord
        $blockedResult = $selected.Blocked
    }
    else {
        $script:ProxyHost = $ProxyServers[0]
        $script:ProxyUri = "http://" + $script:ProxyHost + ":" + $ProxyPort
        $state = "Нет подходящего прокси"
        $color = [ConsoleColor]::Red
        $discordResult = if ($first) { $first.Discord } else { $null }
        $blockedResult = if ($first) { $first.Blocked } else { $null }
    }
    $script:ProxyCandidates = $candidates
    $script:ProxySnapshot = [pscustomobject]@{
        CheckedAt = [DateTime]::UtcNow
        Candidates = $candidates
        SelectedHost = $(if ($selected) { $selected.Host } else { $null })
        SelectedLatencyMs = $(if ($selected) { $selected.LatencyMs } else { 0 })
        Discord = $discordResult
        Blocked = $blockedResult
        State = $state
        Color = $color
    }
    return $script:ProxySnapshot
}
# DNS auto-repair: only invoked during Install/Repair, not during menu rendering.
function Test-NetherusDnsName {
    param([Parameter(Mandatory=$true)][string]$Name, [string]$Server)

    try {
        $params = @{
            Name = $Name
            Type = "A"
            DnsOnly = $true
            QuickTimeout = $true
            ErrorAction = "Stop"
        }
        if (-not [string]::IsNullOrWhiteSpace($Server)) { $params.Server = $Server }
        $answers = @(Resolve-DnsName @params | Where-Object {
            $_.Type -eq "A" -and -not [string]::IsNullOrWhiteSpace([string]$_.IPAddress)
        })
        return ($answers.Count -gt 0)
    }
    catch { return $false }
}

function Invoke-NetherusDnsRepair {
    Write-C "[DNS] Проверяю DNS перед восстановлением Discord..." Cyan

    $names = @("discord.com", "gateway.discord.gg")
    $names += @($ProxyServers)
    $names += @($DrouteProxyServers)
    $names = @($names |
        Where-Object { -not [string]::IsNullOrWhiteSpace($_) } |
        Select-Object -Unique)

    $failed = @()
    foreach ($name in $names) {
        if (Test-NetherusDnsName -Name $name) {
            Write-C ("[DNS OK] " + $name) Green
        }
        else {
            Write-C ("[DNS !] Не разрешается: " + $name) Yellow
            $failed += $name
        }
    }

    if ($failed.Count -eq 0) {
        Write-C "[DNS] Текущие DNS работают. Настройки не изменяю." Green
        return $true
    }

    Write-C "[DNS] Проверяю альтернативные DNS-серверы..." Yellow
    $dnsPools = @(
        [pscustomobject]@{ Name = "Google"; Servers = @("8.8.8.8", "8.8.4.4") },
        [pscustomobject]@{ Name = "Quad9"; Servers = @("9.9.9.9", "149.112.112.112") },
        [pscustomobject]@{ Name = "Cloudflare"; Servers = @("1.1.1.1", "1.0.0.1") }
    )

    $workingPool = $null
    foreach ($pool in $dnsPools) {
        $poolWorks = $true
        foreach ($name in $names) {
            foreach ($server in $pool.Servers) {
                if (-not (Test-NetherusDnsName -Name $name -Server $server)) {
                    $poolWorks = $false
                    break
                }
            }
            if (-not $poolWorks) { break }
        }
        if ($poolWorks) {
            $workingPool = $pool
            Write-C ("[DNS OK] " + $pool.Name + " DNS: " + ($pool.Servers -join ", ")) Green
            break
        }
        else {
            Write-C ("[DNS !] " + $pool.Name + " не прошёл проверку всех адресов.") DarkGray
        }
    }

    if (-not $workingPool) {
        Write-C "[DNS] Не найден альтернативный DNS, который разрешает все проверяемые домены. Сетевые настройки не изменены." Red
        return $false
    }

    # Select only an UP physical adapter with an IPv4 default route.
    # VPN, Docker, WSL and other virtual adapters are intentionally excluded.
    $selectedAdapter = $null
    try {
        $physicalAdapters = @(Get-NetAdapter -Physical -ErrorAction Stop | Where-Object { $_.Status -eq "Up" })
        $defaultRoutes = @(Get-NetRoute -DestinationPrefix "0.0.0.0/0" -AddressFamily IPv4 -ErrorAction Stop)
        $routeCandidates = @()

        foreach ($route in $defaultRoutes) {
            $adapter = $physicalAdapters | Where-Object { $_.InterfaceIndex -eq $route.InterfaceIndex } | Select-Object -First 1
            if (-not $adapter) { continue }
            $ipInterface = Get-NetIPInterface -InterfaceIndex $route.InterfaceIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue
            $interfaceMetric = if ($ipInterface) { [int]$ipInterface.InterfaceMetric } else { 0 }
            $routeCandidates += [pscustomobject]@{
                Adapter = $adapter
                Metric = [int]$route.RouteMetric + $interfaceMetric
            }
        }
        $selectedAdapter = $routeCandidates | Sort-Object Metric | Select-Object -First 1 -ExpandProperty Adapter
    }
    catch {
        Add-DiagnosticError -ErrorRecord $_ -Context "DNS: выбор интерфейса"
        Write-C ("[DNS] Не удалось определить физический интерфейс с маршрутом в интернет: " + $_.Exception.Message) Yellow
        return $false
    }

    if (-not $selectedAdapter) {
        Write-C "[DNS] Не найден активный физический интерфейс с IPv4-маршрутом по умолчанию. Виртуальные интерфейсы не трогаю." Yellow
        return $false
    }

    $interfaceIndex = [int]$selectedAdapter.InterfaceIndex
    $interfaceAlias = [string]$selectedAdapter.Name
    $originalServers = @()
    try {
        $dnsInfo = Get-DnsClientServerAddress -InterfaceIndex $interfaceIndex -AddressFamily IPv4 -ErrorAction Stop
        $originalServers = @($dnsInfo.ServerAddresses | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) })
    }
    catch {
        Add-DiagnosticError -ErrorRecord $_ -Context "DNS: чтение настроек интерфейса"
        Write-C ("[DNS] Не удалось прочитать исходные DNS интерфейса " + $interfaceAlias + ": " + $_.Exception.Message) Yellow
        return $false
    }

    # Keep a first-run snapshot so the user's previous DNS settings are not lost.
    $backupPath = Join-Path $env:LOCALAPPDATA "Pesherkino\DNSFix\dns-backup.json"
    try {
        if (-not (Test-Path -LiteralPath $backupPath)) {
            $backupDir = Split-Path -Parent $backupPath
            New-Item -ItemType Directory -Path $backupDir -Force | Out-Null
            $backup = [pscustomobject]@{
                SavedAt = [DateTime]::Now.ToString("o")
                InterfaceAlias = $interfaceAlias
                InterfaceIndex = $interfaceIndex
                OriginalServers = @($originalServers)
                WasAutomatic = ($originalServers.Count -eq 0)
            }
            $backup | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $backupPath -Encoding UTF8
        }
    }
    catch {
        Add-DiagnosticError -ErrorRecord $_ -Context "DNS: резервное копирование"
        Write-C ("[DNS] Не удалось сохранить резервную копию DNS: " + $_.Exception.Message) Yellow
        return $false
    }

    Write-C ("[DNS] Переключаю DNS только на физическом интерфейсе " + $interfaceAlias + " (ifIndex " + $interfaceIndex + ").") Cyan
    try {
        Set-DnsClientServerAddress -InterfaceIndex $interfaceIndex -ServerAddresses $workingPool.Servers -ErrorAction Stop
        Clear-DnsClientCache

        $postCheck = $true
        foreach ($name in $names) {
            if (-not (Test-NetherusDnsName -Name $name)) {
                $postCheck = $false
                Write-C ("[DNS !] После переключения всё ещё не разрешается: " + $name) Yellow
            }
        }

        if ($postCheck) {
            Write-C ("[DNS OK] DNS восстановлен: " + ($workingPool.Servers -join ", ")) Green
            Write-C ("[DNS] Предыдущие настройки сохранены: " + $backupPath) Gray
            Write-C "[DNS] Изменение DNS постоянное до ручного возврата настроек." Yellow
            return $true
        }

        Write-C "[DNS] Контрольная проверка не прошла. Возвращаю исходные DNS настройки интерфейса." Yellow
        if ($originalServers.Count -gt 0) {
            Set-DnsClientServerAddress -InterfaceIndex $interfaceIndex -ServerAddresses $originalServers -ErrorAction Stop
        }
        else {
            Set-DnsClientServerAddress -InterfaceIndex $interfaceIndex -ResetServerAddresses -ErrorAction Stop
        }
        Clear-DnsClientCache
        return $false
    }
    catch {
        Add-DiagnosticError -ErrorRecord $_ -Context "DNS: изменение настроек"
        Write-C ("[DNS] Не удалось изменить DNS. Возможно, нужны права администратора: " + $_.Exception.Message) Red
        try {
            if ($originalServers.Count -gt 0) {
                Set-DnsClientServerAddress -InterfaceIndex $interfaceIndex -ServerAddresses $originalServers -ErrorAction Stop
            }
            else {
                Set-DnsClientServerAddress -InterfaceIndex $interfaceIndex -ResetServerAddresses -ErrorAction Stop
            }
            Clear-DnsClientCache
        }
        catch {}
        return $false
    }
}

function Get-SystemSummary {
    $isAdmin = $false
    try {
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        $principal = New-Object Security.Principal.WindowsPrincipal($identity)
        $isAdmin = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch {}
    $windows = "Windows"
    try { $windows = (Get-CimInstance Win32_OperatingSystem -ErrorAction Stop).Caption } catch {
        try { $windows = [Environment]::OSVersion.Version.ToString() } catch {}
    }
    $adminLabel = if ($isAdmin) { "Администратор" } else { "обычный запуск" }
    $winState = "$windows · $adminLabel"
    $networkOk=$false; $dnsOk=$false
    # Не используем Test-NetConnection: он выводит собственный progress UI поверх TUI меню.
    # Проверяем TCP напрямую, с ограниченным таймаутом и без вывода в консоль.
    $tcp = $null
    $connectResult = $null
    try {
        $tcp = New-Object System.Net.Sockets.TcpClient
        $connectResult = $tcp.BeginConnect("1.1.1.1",443,$null,$null)
        if ($connectResult.AsyncWaitHandle.WaitOne(1800,$false)) {
            $tcp.EndConnect($connectResult)
            $networkOk = $true
        }
    } catch {
        $networkOk = $false
    } finally {
        if ($connectResult -and $connectResult.AsyncWaitHandle) {
            $connectResult.AsyncWaitHandle.Close()
        }
        if ($tcp) { $tcp.Close() }
    }
    try { $dnsOk=([System.Net.Dns]::GetHostAddresses("discord.com").Count -gt 0) } catch {}
    $internetLabel = if ($networkOk) { "доступен" } else { "нет" }
    $dnsLabel = if ($dnsOk) { "OK" } else { "ошибка" }
    $netState = "Интернет: $internetLabel · DNS: $dnsLabel"
    $windowsColor = [ConsoleColor]::Yellow
    if ($isAdmin) { $windowsColor = [ConsoleColor]::Green }
    $networkColor = [ConsoleColor]::Red
    if ($networkOk -and $dnsOk) { $networkColor = [ConsoleColor]::Green }
    return [pscustomobject]@{ Windows=$winState; WindowsColor=$windowsColor; Network=$netState; NetworkColor=$networkColor }
}

function Select-ProxyServer {
    Show-Header
    Write-C "Проверяю доступность прокси-серверов..." Cyan
    $snapshot = Get-ProxySnapshot -Refresh
    foreach($candidate in $script:ProxyCandidates) {
        $color=if($candidate.Success){[ConsoleColor]::Green}else{[ConsoleColor]::Red}
        $mark=if($candidate.Host -eq $script:ProxyHost){" ← выбран"}else{""}
        $availabilityLabel = if ($candidate.Success) { "доступен" } else { "ошибка" }
        Write-C ("{0} · {1} · {2} мс{3}" -f $candidate.Host,$availabilityLabel,$candidate.LatencyMs,$mark) $color
        if(-not $candidate.Success){Write-C ("  "+$candidate.Detail) DarkGray}
    }
    $available=@($script:ProxyCandidates|Where-Object {$_.Success})
    if($available.Count -eq 0){Write-C "Нет доступных серверов." Red;return}
    Write-Host ""
    Write-C "Введите номер сервера или Enter для автоматического выбора:" Yellow
    for($i=0;$i -lt $available.Count;$i++){Write-C ("{0}. {1} ({2} мс)" -f ($i+1),$available[$i].Host,$available[$i].LatencyMs) White}
    $choice=Read-Host
    if([string]::IsNullOrWhiteSpace($choice)){return}
    $index=0
    if([int]::TryParse($choice,[ref]$index) -and $index -ge 1 -and $index -le $available.Count){
        $selected=$available[$index-1]
        $script:ProxyHost=$selected.Host;$script:ProxyUri=$selected.Uri
        if($script:Engine -eq "droute"){$script:ManualDrouteProxyHost=$selected.Host}
        else{$script:ManualProxyHost=$selected.Host}
        $script:ProxySnapshot.SelectedHost=$selected.Host
        $script:ProxySnapshot.SelectedLatencyMs=$selected.LatencyMs
        $script:ProxySnapshot.State="Работает · $($selected.Host) · $($selected.LatencyMs) мс"
        $script:ProxySnapshot.Color=[ConsoleColor]::Green
        Write-C "Выбран сервер $($selected.Host)." Green
    } else {Write-C "Некорректный выбор." Yellow}
}

function Get-MenuSnapshot {
    param([switch]$RefreshNetwork, [switch]$SkipNetwork)
    $dirs = @(Get-ActiveDiscordDirs)
    $states = @($dirs | ForEach-Object { Get-DroverState -Dir $_ })
    $primaryLabel = "Установить Discord"
    $primaryHint = "И настроить подключение"
    $primaryAction = "InstallDiscord"
    $droverState = "Не настроено"
    $droverColor = [ConsoleColor]::Gray
    if ($dirs.Count -gt 0) {
        $primaryLabel = "Настроить подключение"; $primaryHint = "Через прокси Pesherkino"; $primaryAction = "Install"
        if (@($states | Where-Object { $_ -ne "Pesherkino" }).Count -eq 0) {
            $droverState = "Настроено"; $droverColor = [ConsoleColor]::Green
            $primaryLabel = "Открыть Discord"; $primaryHint = "Войти в аккаунт или продолжить"; $primaryAction = "Launch"
        }
        elseif ($states -contains "Pesherkino" -or $states -contains "PesherkinoPartial" -or $states -contains "Partial") {
            $droverState = "Нужно восстановить"; $droverColor = [ConsoleColor]::Yellow
            $primaryLabel = "Восстановить подключение"; $primaryHint = "Настроить актуальную версию"; $primaryAction = "Repair"
        }
        elseif ($states -contains "OtherDrover") { $droverState = "Другие настройки"; $droverColor = [ConsoleColor]::Yellow }
        # A Discord update creates a new app-* directory without our files.
        elseif (@(Get-DiscordDirs | Where-Object { (Get-DroverState -Dir $_) -eq "Pesherkino" }).Count -gt 0) {
            $droverState = "Нужно восстановить"; $droverColor = [ConsoleColor]::Yellow
            $primaryLabel = "Восстановить подключение"; $primaryHint = "После обновления Discord"; $primaryAction = "Repair"
        }
    }
    $telegramWeb = Get-TelegramWebState
    $telegramWebState = if ($telegramWeb.IsActive) { "Установлен · активен" } else { "Не установлен" }
    $telegramWebColor = if ($telegramWeb.IsActive) { [ConsoleColor]::Green } else { [ConsoleColor]::Gray }
    $network = $script:ProxySnapshot
    if (-not $SkipNetwork) { $network = Get-ProxySnapshot -Refresh:$RefreshNetwork }
    return [pscustomobject]@{
        ProxyState = $(if ($network) { $network.State } else { "Не проверен" })
        SystemState = (Get-SystemSummary).Windows
        SystemColor = (Get-SystemSummary).WindowsColor
        NetworkState = (Get-SystemSummary).Network
        NetworkColor = (Get-SystemSummary).NetworkColor
        ProxyColor = $(if ($network) { $network.Color } else { [ConsoleColor]::Gray })
        DiscordState = $(if ($dirs.Count -gt 0) { "Установлен · вариантов: " + $dirs.Count } else { "Не установлен" })
        DiscordColor = $(if ($dirs.Count -gt 0) { [ConsoleColor]::Green } else { [ConsoleColor]::Gray })
        TelegramWebState = $telegramWebState
        TelegramWebColor = $telegramWebColor
        DroverState = $droverState; DroverColor = $droverColor
        PrimaryLabel = $primaryLabel; PrimaryHint = $primaryHint; PrimaryAction = $primaryAction
        Directories = $dirs
    }
}

function Test-DiscordWebRequest {
    param([string]$Uri, [string]$Method = "Get")
    $oldTls = [Net.ServicePointManager]::SecurityProtocol
    try {
        [Net.ServicePointManager]::SecurityProtocol = $oldTls -bor [Net.SecurityProtocolType]::Tls12
        $response = Invoke-WebRequest -Uri $Uri -Method $Method -Proxy $ProxyUri -UseBasicParsing -TimeoutSec 20 -MaximumRedirection 8
        return [pscustomobject]@{ Success = $true; StatusCode = [int]$response.StatusCode; Detail = "HTTPS доступен" }
    }
    catch {
        $code = 0
        try { $code = [int]$_.Exception.Response.StatusCode } catch {}
        return [pscustomobject]@{ Success = $false; StatusCode = $code; Detail = Protect-ReportText $_.Exception.Message }
    }
    finally { [Net.ServicePointManager]::SecurityProtocol = $oldTls }
}

function Show-Status {
    Show-Header
    Write-C "Проверяю соединение. Это может занять около минуты." Cyan
    $network = Get-ProxySnapshot -Refresh
    if($script:Engine -eq "droute") {
        $gateway = Test-Socks5Connect -ProxyServer $network.SelectedHost -TargetHost "gateway.discord.gg" -TargetPort 443
        $api = Test-Socks5Connect -ProxyServer $network.SelectedHost -TargetHost "discord.com" -TargetPort 443
        $download = [pscustomobject]@{Success=$true;StatusCode=0;Detail="Загрузка установщика выполняется напрямую; проверка SOCKS5 клиента пройдена"}
    } else {
        $gateway = Test-ProxyConnect -TargetHost "gateway.discord.gg"
        $api = Test-DiscordWebRequest -Uri "https://discord.com/api/v10/gateway"
        $download = Test-DiscordWebRequest -Uri $DiscordDownloadUrl -Method Head
    }
    $script:LastDiagnostic = @(
        [pscustomobject]@{ Name = "Прокси → discord.com"; Good = $network.Discord.Success; Code = $network.Discord.StatusCode; Detail = $network.Discord.StatusLine },
        [pscustomobject]@{ Name = "Посторонние сайты запрещены"; Good = ($network.Blocked -and $network.Blocked.StatusCode -eq 403); Code = $(if ($network.Blocked) { $network.Blocked.StatusCode } else { 0 }); Detail = $(if ($network.Blocked) { $network.Blocked.StatusLine } else { "Не проверено: прокси недоступен" }) },
        [pscustomobject]@{ Name = "Gateway · CONNECT"; Good = $gateway.Success; Code = $gateway.StatusCode; Detail = $gateway.StatusLine },
        [pscustomobject]@{ Name = "API Discord · HTTPS"; Good = $api.Success; Code = $api.StatusCode; Detail = $api.Detail },
        [pscustomobject]@{ Name = "Установщик · HTTPS и CDN"; Good = $download.Success; Code = $download.StatusCode; Detail = $download.Detail }
    )
    Write-Host ""
    foreach ($check in $script:LastDiagnostic) {
        $mark = if ($check.Good) { "[OK]" } else { "[!]" }
        $color = if ($check.Good) { [ConsoleColor]::Green } else { [ConsoleColor]::Yellow }
        Write-C ("$mark " + $check.Name + " · HTTP " + $check.Code) $color
        if (-not $check.Good) { Write-C ("    " + $check.Detail) Gray }
    }
    $snapshot = Get-MenuSnapshot -SkipNetwork
    Write-C ("Discord: " + $snapshot.DiscordState) $snapshot.DiscordColor
    Write-C ("Подключение: " + $snapshot.DroverState) $snapshot.DroverColor
    Write-C "Проверка Gateway подтверждает CONNECT, вход и голос проверяются в приложении." Gray
    if (@($script:LastDiagnostic | Where-Object { -not $_.Good }).Count -gt 0) {
        Write-C "Что сделать: проверьте интернет, доступ к прокси и его список разрешённых доменов." Yellow
        Write-C "Для поддержки выберите «Сохранить отчёт»." Yellow
    }
}
function Save-DiagnosticReport {
    try {
        $folder = [Environment]::GetFolderPath([Environment+SpecialFolder]::MyDocuments)
        if ([string]::IsNullOrWhiteSpace($folder)) { $folder = Join-Path $env:LOCALAPPDATA "Pesherkino" }
        $folder = Join-Path $folder "Pesherkino-Reports"
        New-Item -ItemType Directory -Path $folder -Force | Out-Null
        $path = Join-Path $folder ("Pesherkino-Discord-" + [DateTime]::Now.ToString("yyyyMMdd-HHmmss-fff") + ".txt")
        $snapshot = Get-MenuSnapshot -SkipNetwork
        $lines = New-Object System.Collections.Generic.List[string]
        $lines.Add("PESHERKINO FIX | интерфейс 2.1")
        $lines.Add("Дата: " + [DateTimeOffset]::Now.ToString("o"))
        $lines.Add("PowerShell: " + $PSVersionTable.PSVersion)
        $lines.Add("ОС: " + [Environment]::OSVersion.Version + "; x64: " + [Environment]::Is64BitOperatingSystem)
        $activePort = if($script:Engine -eq "droute"){$DrouteProxyPort}else{$ProxyPort}
        $lines.Add("Ядро: " + $script:Engine)
        $lines.Add("Прокси: " + $ProxyHost + ":" + $activePort)
        $lines.Add("Discord: " + $snapshot.DiscordState + "; подключение: " + $snapshot.DroverState)
        foreach ($dir in $snapshot.Directories) { $lines.Add("Версия Discord: " + (Protect-ReportText $dir)) }
        $lines.Add(""); $lines.Add("Последняя диагностика:")
        if ($script:LastDiagnostic.Count -eq 0) { $lines.Add("Не выполнялась. Выберите «Проверить соединение» для подробностей.") }
        foreach ($check in $script:LastDiagnostic) {
            $lines.Add(("{0}: {1}; HTTP {2}; {3}" -f $check.Name,$check.Good,$check.Code,(Protect-ReportText $check.Detail)))
        }
        $lines.Add(""); $lines.Add("Подробные ошибки PowerShell:")
        if ($script:DiagnosticErrors.Count -eq 0) { $lines.Add("Зафиксированных исключений нет.") }
        foreach ($errorEntry in $script:DiagnosticErrors) { $lines.Add($errorEntry); $lines.Add("") }
        $lines.Add(""); $lines.Add("События этой сессии:")
        foreach ($event in $script:SessionEvents) { $lines.Add((Protect-ReportText $event)) }
        [IO.File]::WriteAllLines($path,$lines.ToArray(),(New-Object Text.UTF8Encoding($true)))
        Write-C "[OK] Отчёт сохранён:" Green
        Write-C $path White
        Write-C "Просмотрите файл и при необходимости отправьте его в @pesherkino_support." Gray
        return $path
    }
    catch { Add-DiagnosticError -ErrorRecord $_ -Context "Не удалось сохранить локальный диагностический отчёт"; Write-C ("Не удалось сохранить отчёт: " + $_.Exception.Message) Red }
}

function Get-CompatibilityHome {
    $path = Join-Path $LocalDir "Compatibility"
    [void][IO.Directory]::CreateDirectory($path)
    return $path
}

function New-CompatibilityBackup {
    param([string]$Kind)
    $name = $Kind + "-" + [DateTime]::UtcNow.ToString("yyyyMMdd-HHmmss") + "-" + [guid]::NewGuid().ToString("N").Substring(0,8)
    $path = Join-Path (Get-CompatibilityHome) $name
    [void][IO.Directory]::CreateDirectory($path)
    return $path
}

function Write-CompatibilityJson {
    param([string]$Path, [object]$Value)
    [IO.File]::WriteAllText($Path,($Value | ConvertTo-Json -Depth 64),(New-Object Text.UTF8Encoding($false)))
}

function ConvertTo-ProxyCidrs {
    param([string[]]$Addresses)
    $result = @()
    foreach ($address in $Addresses) {
        $ip = $null
        if (-not [Net.IPAddress]::TryParse($address.Trim(),[ref]$ip)) { throw "Некорректный IP прокси: $address" }
        $bytes = $ip.GetAddressBytes()
        if ($ip.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetwork) {
            # Reject FakeDNS/benchmark ranges, loopback and non-public answers.
            if ($bytes[0] -eq 0 -or $bytes[0] -eq 10 -or $bytes[0] -eq 127 -or $bytes[0] -ge 224 -or
                ($bytes[0] -eq 169 -and $bytes[1] -eq 254) -or ($bytes[0] -eq 172 -and $bytes[1] -ge 16 -and $bytes[1] -le 31) -or
                ($bytes[0] -eq 192 -and $bytes[1] -eq 168) -or ($bytes[0] -eq 198 -and $bytes[1] -ge 18 -and $bytes[1] -le 19)) {
                throw "DNS вернул локальный или FakeDNS IP $ip. Нужен настоящий публичный IP сервера прокси."
            }
            $result += $ip.ToString() + "/32"
        }
        elseif ($ip.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetworkV6) {
            if (($bytes[0] -band 0xE0) -ne 0x20 -or $ip.ScopeId -ne 0) { throw "Нужен публичный IPv6 прокси: $ip" }
            $result += $ip.ToString() + "/128"
        }
    }
    if (-not $result.Count) { throw "IP сервера прокси не указан." }
    return @($result | Sort-Object -Unique)
}

function Get-CompatibilityProxyCidrs {
    $addresses = @()
    try {
        $lookup = [Net.Dns]::GetHostAddressesAsync($ProxyHost)
        if (-not $lookup.Wait(5000)) { throw "DNS timeout" }
        $addresses = @($lookup.Result | ForEach-Object { $_.ToString() })
        $cidrs = @(ConvertTo-ProxyCidrs $addresses)
        Write-C ("IP прокси: " + ($cidrs -join ", ")) Gray
        return $cidrs
    }
    catch {
        Write-C "Не удалось получить настоящий IP прокси. Happ может подменять DNS." Yellow
        $answer = Read-Host "Укажите публичный IP сервера $ProxyHost (несколько через запятую), Enter — отмена"
        if ([string]::IsNullOrWhiteSpace($answer)) { return @() }
        return @(ConvertTo-ProxyCidrs ($answer -split '\s*,\s*'))
    }
}

function Read-HappRoutingProfile {
    param([string]$Text)
    $Text = $Text.Trim().TrimStart([char]0xFEFF)
    if ($Text -match '^happ://routing/(?:onadd|add)/([^\s]+)$') {
        $base64 = [Uri]::UnescapeDataString($Matches[1]).Replace('-','+').Replace('_','/')
        $base64 = $base64.PadRight($base64.Length + ((4 - $base64.Length % 4) % 4),'=')
        $Text = (New-Object Text.UTF8Encoding($false,$true)).GetString([Convert]::FromBase64String($base64))
    }
    if ($Text.Length -gt 262144) { throw "Профиль маршрутизации слишком большой." }
    $profile = $Text | ConvertFrom-Json
    if ($null -eq $profile -or $profile -isnot [pscustomobject] -or
        [string]::IsNullOrWhiteSpace([string]$profile.Name) -or $null -eq $profile.PSObject.Properties['GlobalProxy']) {
        throw "Нужен экспорт профиля маршрутизации Happ с Name и GlobalProxy, а не ключ VPN или подписка."
    }
    foreach ($key in @('inbounds','outbounds','routing','servers','password','token')) {
        if ($null -ne $profile.PSObject.Properties[$key]) { throw "Это конфигурация подключения. Экспортируйте только профиль маршрутизации Happ." }
    }
    foreach ($key in @('DirectSites','DirectIp','ProxySites','ProxyIp','BlockSites','BlockIp')) {
        $property = $profile.PSObject.Properties[$key]
        if ($property -and $null -ne $property.Value) {
            if ($property.Value -isnot [array]) { throw "Поле $key должно быть массивом." }
            foreach ($entry in $property.Value) { if ($entry -isnot [string]) { throw "Некорректное правило в $key." } }
        }
    }
    return $profile
}

function ConvertTo-HappRoutingLink {
    param([object]$Profile)
    $json = $Profile | ConvertTo-Json -Depth 64 -Compress
    return "happ://routing/add/" + [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($json))
}

function Add-HappProxyRules {
    param([object]$Profile, [string[]]$Cidrs)
    # Clone before editing: exported settings are also the rollback source.
    $copy = Read-HappRoutingProfile ($Profile | ConvertTo-Json -Depth 64)
    $domainRule = "full:" + $ProxyHost
    foreach ($pair in @(@{Key='DirectSites'; Values=@($domainRule)},@{Key='DirectIp'; Values=$Cidrs})) {
        $values = @($copy.($pair.Key) | Where-Object { $null -ne $_ }) + @($pair.Values)
        $copy | Add-Member NoteProperty $pair.Key @($values | Select-Object -Unique) -Force
    }
    # Only remove exact conflicting rules; broad geosite/geoip rules remain intact.
    foreach ($key in @('ProxySites','BlockSites')) {
        if ($copy.PSObject.Properties[$key]) {
            $values = @($copy.$key | Where-Object { $_ -ine $ProxyHost -and $_ -ine $domainRule -and $_ -ine ('domain:' + $ProxyHost) })
            $copy.$key = $values
        }
    }
    foreach ($key in @('ProxyIp','BlockIp')) {
        if ($copy.PSObject.Properties[$key]) {
            $values = @($copy.$key | Where-Object { $rule = $_; -not (@($Cidrs | ForEach-Object { $_; ($_ -split '/')[0] }) -contains $rule) })
            $copy.$key = $values
        }
    }
    $hosts = $copy.DnsHosts
    if ($null -eq $hosts) { $hosts = [pscustomobject]@{} }
    if ($hosts -isnot [pscustomobject]) { throw "DnsHosts должен быть JSON-объектом." }
    $ips = @($Cidrs | ForEach-Object { ($_ -split '/')[0] })
    $hostValue = if ($ips.Count -eq 1) { $ips[0] } else { $ips }
    $hosts | Add-Member NoteProperty $ProxyHost $hostValue -Force
    $copy | Add-Member NoteProperty DnsHosts $hosts -Force
    return $copy
}

function Open-HappRoutingLink {
    param([string]$Link)
    try { Set-Clipboard -Value $Link -ErrorAction Stop; Write-C "Ссылка маршрутизации скопирована. В Happ её можно импортировать из буфера." Gray } catch {}
    try { Start-Process -FilePath $Link -ErrorAction Stop | Out-Null }
    catch { Write-C "Не удалось открыть Happ автоматически. Импортируйте сохранённую ссылку из файла routing-link.txt." Yellow }
}

function Set-HappCompatibility {
    Show-Header
    Write-C "Happ TUN · исключение для прокси Pesherkino" Cyan
    Write-C "В Happ экспортируйте активный профиль маршрутизации нужной подписки." White
    Write-C "Потребуется ссылка happ://routing/add/... или JSON-файл этого профиля." Gray
    Write-C "При JSON-подписке, запрещающей импорт маршрутизации, используйте исключение по приложению ниже." Yellow
    $answer = Read-Host "Вставьте ссылку / путь к JSON-файлу; C — взять из буфера; Enter — показать исключение Discord из TUN"
    if ([string]::IsNullOrWhiteSpace($answer)) { Show-HappAppBypass; return }
    if ($answer -ieq 'C') { $answer = [string](Get-Clipboard -Raw -ErrorAction Stop) }
    $candidate = $answer.Trim().Trim('"')
    if ($candidate -notmatch '^(happ://|\{)' -and (Test-Path -LiteralPath $candidate -PathType Leaf)) {
        if ((Get-Item -LiteralPath $candidate).Length -gt 262144) { throw "JSON-файл слишком большой." }
        $answer = [IO.File]::ReadAllText($candidate)
    }
    $profile = Read-HappRoutingProfile $answer
    $cidrs = @(Get-CompatibilityProxyCidrs)
    if (-not $cidrs.Count) { return }
    $updated = Add-HappProxyRules $profile $cidrs
    $backup = New-CompatibilityBackup "Happ"
    Write-CompatibilityJson (Join-Path $backup 'before.json') $profile
    Write-CompatibilityJson (Join-Path $backup 'routing.json') $updated
    $link = ConvertTo-HappRoutingLink $updated
    [IO.File]::WriteAllText((Join-Path $backup 'routing-link.txt'),$link,(New-Object Text.UTF8Encoding($false)))
    Write-CompatibilityJson (Join-Path $backup 'manifest.json') ([ordered]@{Kind='Happ'; Name=[string]$profile.Name; Created=[DateTime]::UtcNow.ToString('o')})
    Write-C ("[OK] Профиль подготовлен: " + $profile.Name) Green
    Write-C ("Резервная копия и ссылка: " + $backup) Gray
    Open-HappRoutingLink $link
    Write-C "Завершите импорт в нужную подписку Happ, выберите этот профиль и переподключите TUN." White
    Write-C "Порядок правил сохранён. Если широкое Proxy/Block-правило перехватывает прокси, проверьте приоритет Direct в Happ." Yellow
    Write-C "IP закреплён в DnsHosts: при смене IP сервера повторите настройку." Gray
    Show-HappAppBypass
}

function Show-HappAppBypass {
    Write-C "Для голоса: Happ → настройки прокси для приложений → режим исключений (Bypass)." Cyan
    Write-C "Добавьте установленные Discord / Discord PTB / Discord Canary и переподключите TUN." White
    Write-C "В актуальном Happ используйте Xray TUN с поддержкой исключений приложений." Gray
    foreach ($dir in @(Get-ActiveDiscordDirs)) {
        foreach ($name in @('Discord.exe','DiscordPTB.exe','DiscordCanary.exe')) {
            $exe = Join-Path $dir $name
            if (Test-Path -LiteralPath $exe) { Write-C $exe Gray }
        }
    }
    Write-C "После обновления Discord проверьте путь исключения. Затем проверьте вход и голосовой канал." Gray
    Write-C "Импорт маршрутизации не меняет список приложений автоматически." Gray
}

function Get-ZapretService {
    try { return Get-CimInstance Win32_Service -Filter "Name='zapret'" -ErrorAction Stop } catch { return $null }
}

function Get-WinwsExecutable {
    param([string]$CommandLine)
    if ($CommandLine -match '^\s*"([^"]*\\winws\.exe)"(?:\s|$)') { return $Matches[1] }
    if ($CommandLine -match '^\s*([^\s"]*\\winws\.exe)(?:\s|$)') { return $Matches[1] }
    return $null
}

function Test-FlowsealFolder {
    param([string]$Path)
    return ((Test-Path -LiteralPath (Join-Path $Path 'service.bat') -PathType Leaf) -and
        (Test-Path -LiteralPath (Join-Path $Path 'bin\winws.exe') -PathType Leaf) -and
        (Test-Path -LiteralPath (Join-Path $Path 'lists') -PathType Container) -and
        @((Get-ChildItem -LiteralPath $Path -Filter 'general*.bat' -File -ErrorAction SilentlyContinue)).Count -gt 0)
}

function Get-ZapretFolders {
    $candidates = @()
    $service = Get-ZapretService
    if ($service) {
        $exe = Get-WinwsExecutable $service.PathName
        if ($exe) { $candidates += Split-Path (Split-Path $exe -Parent) -Parent }
    }
    try {
        foreach ($process in @(Get-CimInstance Win32_Process -Filter "Name='winws.exe'" -ErrorAction Stop)) {
            if ($process.ExecutablePath) { $candidates += Split-Path (Split-Path $process.ExecutablePath -Parent) -Parent }
        }
    } catch {}
    foreach ($path in @($candidates | Select-Object -Unique)) { if (Test-FlowsealFolder $path) { $path } }
}

function Select-ZapretFolder {
    $found = @(Get-ZapretFolders)
    for ($i=0; $i -lt $found.Count; $i++) { Write-C (([string]($i+1)) + ". " + $found[$i]) White }
    Write-C "Папка может находиться на любом диске. Укажите корень сборки с service.bat, bin и lists." Gray
    $answer = Read-Host "Введите путь или номер найденной папки; Enter — отмена"
    if ([string]::IsNullOrWhiteSpace($answer)) { return $null }
    $number = 0
    if ([int]::TryParse($answer,[ref]$number) -and $number -ge 1 -and $number -le $found.Count) { $answer = $found[$number-1] }
    $path = (Resolve-Path -LiteralPath $answer.Trim().Trim('"') -ErrorAction Stop).ProviderPath
    if (-not (Test-FlowsealFolder $path)) { throw "В этой папке не найдена сборка Flowseal: нужны service.bat, bin\winws.exe, lists и general*.bat." }
    # Flowseal's cmd/service parser expands these characters even inside quotes.
    if ($path -match '[%!\r\n"]') { throw "Для Flowseal нужен путь без %, ! и кавычек. Переместите папку и повторите." }
    return $path
}

function Read-ZapretBatch {
    param([string]$Path)
    $bytes = [IO.File]::ReadAllBytes($Path)
    if ($bytes.Length -gt 1048576) { throw "Слишком большой BAT: $Path" }
    $bom = $bytes.Length -ge 3 -and $bytes[0] -eq 239 -and $bytes[1] -eq 187 -and $bytes[2] -eq 191
    $encoding = New-Object Text.UTF8Encoding($bom,$true)
    try { $text = $encoding.GetString($bytes).TrimStart([char]0xFEFF) }
    catch { throw "BAT должен быть в UTF-8, как актуальная сборка Flowseal: $Path" }
    return [pscustomobject]@{Text=$text; Encoding=$encoding}
}

function Add-ZapretCompatibilityProfiles {
    param([string]$Text, [string]$IpSetPath, [switch]$Batch)
    if ($Text.Contains('pesherkino-proxy-ip.txt')) { return $Text }
    $checkPath = if ($Batch) { $IpSetPath -replace '^%LISTS%', '' } else { $IpSetPath }
    if ($checkPath -match '[%!\r\n"]') { throw "Некорректный путь списка IP." }
    # An action-free profile passes matching packets unchanged. Profiles are first-match.
    $profiles = '--filter-tcp=' + $ProxyPort + ' --ipset="' + $IpSetPath + '" --new '
    $profiles += '--filter-udp=19294-19344,50000-65535 --filter-l7=discord,stun --new '
    $searchStart = 0
    if ($Batch) {
        $launches = [regex]::Matches($Text,'(?im)^\s*start\s+[^\r\n]*"%BIN%winws\.exe"[^\r\n]*')
        if ($launches.Count -ne 1 -or $Text -notmatch '(?im)^\s*set\s+"LISTS=%~dp0lists\\"\s*$') {
            throw "Неподдерживаемый формат BAT. Ожидается актуальная стратегия Flowseal с одним запуском winws.exe."
        }
        $searchStart = $launches[0].Index + $launches[0].Length
        if (-not $launches[0].Value.TrimEnd().EndsWith('^')) { throw "Параметры winws должны продолжаться на следующей строке." }
        $newline = if ($Text.Contains("`r`n")) { "`r`n" } else { "`n" }
        $profiles = $profiles.Replace(' --new ',(' --new ^' + $newline))
    }
    $match = [regex]::Match($Text.Substring($searchStart),'--filter-(?:tcp|udp|l7|l3)=')
    if (-not $match.Success) { throw "Не найдены профили фильтрации winws." }
    $position = $searchStart + $match.Index
    if ($Batch -and $Text.Substring($searchStart,$match.Index) -notmatch '^\s*$') { throw "Неизвестные параметры перед первым профилем BAT." }
    return $Text.Insert($position,$profiles)
}

function Test-CompatibilityAdmin {
    try {
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        return (New-Object Security.Principal.WindowsPrincipal($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch { return $false }
}

function Set-ZapretServicePath {
    param([string]$PathName)
    $service = Get-ZapretService
    if (-not $service) { throw "Служба zapret больше не найдена." }
    $running = $service.State -eq 'Running'
    if ($running) { Stop-Service -Name zapret -ErrorAction Stop }
    try {
        $result = Invoke-CimMethod -InputObject $service -MethodName Change -Arguments @{PathName=$PathName} -ErrorAction Stop
        if ($result.ReturnValue -ne 0) { throw "Не удалось изменить службу zapret, код $($result.ReturnValue)." }
    }
    finally { if ($running) { Start-Service -Name zapret -ErrorAction Stop } }
}

function Restore-ZapretBackup {
    param([string]$Backup)
    $manifest = [IO.File]::ReadAllText((Join-Path $Backup 'manifest.json')) | ConvertFrom-Json
    if ($manifest.Kind -ne 'Zapret') { throw "Это не резервная копия Zapret." }
    # Preflight everything: never overwrite edits made after our configuration.
    foreach ($file in $manifest.Files) {
        if (Test-Path -LiteralPath $file.Path) {
            $hash = (Get-FileHash -LiteralPath $file.Path -Algorithm SHA256).Hash
            if ($hash -ne $file.AfterHash -and $hash -ne $file.BeforeHash) { throw "Файл изменён после настройки: $($file.Path). Сохраните свои изменения перед откатом." }
        }
        elseif ($file.BeforeExists) { throw "Исходный файл перемещён или удалён: $($file.Path)." }
        if ($file.BeforeExists -and (Get-FileHash -LiteralPath (Join-Path $Backup $file.Copy) -Algorithm SHA256).Hash -ne $file.BeforeHash) {
            throw "Резервная копия повреждена: $($file.Copy)."
        }
    }
    $service = $null
    if ($manifest.ServiceBefore) {
        $service = Get-ZapretService
        if (-not $service -or ($service.PathName -ne $manifest.ServiceAfter -and $service.PathName -ne $manifest.ServiceBefore)) { throw "Конфигурация службы zapret изменилась. Автоматический откат остановлен." }
        if (-not (Test-CompatibilityAdmin)) { throw "Для отката службы запустите PowerShell от администратора." }
    }
    foreach ($file in $manifest.Files) {
        if ($file.BeforeExists) { [IO.File]::Copy((Join-Path $Backup $file.Copy),$file.Path,$true) }
        elseif (Test-Path -LiteralPath $file.Path) { Remove-Item -LiteralPath $file.Path -ErrorAction Stop }
    }
    if ($service -and $service.PathName -ne $manifest.ServiceBefore) { Set-ZapretServicePath $manifest.ServiceBefore }
    if ($service -and $manifest.ServiceWasRunning -and (Get-ZapretService).State -ne 'Running') { Start-Service -Name zapret -ErrorAction Stop }
    $manifest | Add-Member NoteProperty Restored $true -Force
    Write-CompatibilityJson (Join-Path $Backup 'manifest.json') $manifest
}

function Set-ZapretCompatibility {
    Show-Header
    Write-C "Flowseal Zapret · совместимость с Pesherkino" Cyan
    $folder = Select-ZapretFolder
    if (-not $folder) { return }
    $service = Get-ZapretService
    $serviceExe = if ($service) { Get-WinwsExecutable $service.PathName } else { $null }
    $ownsService = $serviceExe -and $serviceExe -ieq (Join-Path $folder 'bin\winws.exe')
    if ($ownsService -and -not (Test-CompatibilityAdmin)) { throw "Для изменения установленной службы Zapret запустите PowerShell от администратора и повторите этот пункт." }
    foreach ($directory in @(Get-ChildItem -LiteralPath (Get-CompatibilityHome) -Directory)) {
        $manifestPath = Join-Path $directory.FullName 'manifest.json'
        if (Test-Path -LiteralPath $manifestPath) {
            $old = [IO.File]::ReadAllText($manifestPath) | ConvertFrom-Json
            if ($old.Kind -eq 'Zapret' -and $old.Folder -ieq $folder -and -not $old.Restored) {
                Write-C "Эта папка уже настроена. Для смены IP или обновлённой сборки сначала отмените прежние изменения." Yellow
                return
            }
        }
    }
    $cidrs = @(Get-CompatibilityProxyCidrs)
    if (-not $cidrs.Count) { return }
    $ipset = Join-Path $folder 'lists\pesherkino-proxy-ip.txt'
    $changes = @([pscustomobject]@{Path=$ipset; Text=($cidrs -join "`r`n") + "`r`n"; Encoding=(New-Object Text.UTF8Encoding($false))})
    # Prepare every strategy before changing any file, including installed-service arguments.
    foreach ($bat in @(Get-ChildItem -LiteralPath $folder -Filter 'general*.bat' -File)) {
        $source = Read-ZapretBatch $bat.FullName
        $updated = Add-ZapretCompatibilityProfiles $source.Text '%LISTS%pesherkino-proxy-ip.txt' -Batch
        if ($updated -ne $source.Text) { $changes += [pscustomobject]@{Path=$bat.FullName; Text=$updated; Encoding=$source.Encoding} }
    }
    $serviceAfter = if ($ownsService) { Add-ZapretCompatibilityProfiles $service.PathName $ipset } else { $null }
    $backup = New-CompatibilityBackup 'Zapret'
    $records = @()
    foreach ($change in $changes) {
        $exists = Test-Path -LiteralPath $change.Path -PathType Leaf
        $copy = [string]$records.Count + '.bak'
        $beforeHash = $null
        if ($exists) {
            [IO.File]::Copy($change.Path,(Join-Path $backup $copy),$false)
            $beforeHash = (Get-FileHash -LiteralPath $change.Path -Algorithm SHA256).Hash
        }
        $records += [pscustomobject]@{Path=$change.Path; Copy=$copy; BeforeExists=$exists; BeforeHash=$beforeHash; AfterHash=$beforeHash}
    }
    $manifest = [pscustomobject]@{Kind='Zapret'; Folder=$folder; Created=[DateTime]::UtcNow.ToString('o'); Files=$records;
        ServiceBefore=$(if ($ownsService) { $service.PathName } else { $null }); ServiceAfter=$serviceAfter;
        ServiceWasRunning=($ownsService -and $service.State -eq 'Running'); Restored=$false}
    $manifestPath = Join-Path $backup 'manifest.json'
    Write-CompatibilityJson $manifestPath $manifest
    try {
        for ($i=0; $i -lt $changes.Count; $i++) {
            [IO.File]::WriteAllText($changes[$i].Path,$changes[$i].Text,$changes[$i].Encoding)
            $records[$i].AfterHash = (Get-FileHash -LiteralPath $changes[$i].Path -Algorithm SHA256).Hash
            Write-CompatibilityJson $manifestPath $manifest
        }
        if ($ownsService -and $serviceAfter -ne $service.PathName) { Set-ZapretServicePath $serviceAfter }
    }
    catch {
        $failure = $_.Exception.Message
        try { Restore-ZapretBackup $backup }
        catch { Write-C ("Автоматический откат не завершён: " + $_.Exception.Message + ". Копии: " + $backup) Red }
        throw "Настройка Zapret не завершена: $failure"
    }
    Write-C ("[OK] Добавлены правила в стратегий: " + ($changes.Count-1)) Green
    Write-C "Соединение с прокси и распознанный Discord/STUN UDP проходят без дополнительной обработки Zapret." White
    Write-C ("Резервная копия: " + $backup) Gray
    if ($ownsService) { Write-C "Параметры службы обновлены; работающая служба перезапущена." Green }
    else { Write-C "Перезапустите запущенный general*.bat из этой папки, чтобы применить параметры." Yellow }
    Write-C "Проверьте вход в Discord и голос. После обновления сборки проверьте совместимость повторно." Gray
}

function Restore-Compatibility {
    $backups = @(Get-ChildItem -LiteralPath (Get-CompatibilityHome) -Directory | Where-Object {
        Test-Path -LiteralPath (Join-Path $_.FullName 'manifest.json')
    } | Sort-Object Name -Descending)
    if (-not $backups.Count) { Write-C "Резервных копий пока нет." Gray; return }
    for ($i=0; $i -lt $backups.Count; $i++) { Write-C (([string]($i+1)) + '. ' + $backups[$i].Name) White }
    $answer = Read-Host "Номер копии для отката; Enter — отмена"
    $number = 0
    if (-not [int]::TryParse($answer,[ref]$number) -or $number -lt 1 -or $number -gt $backups.Count) { return }
    $backup = $backups[$number-1].FullName
    $manifest = [IO.File]::ReadAllText((Join-Path $backup 'manifest.json')) | ConvertFrom-Json
    if ($manifest.Kind -eq 'Happ') {
        $profile = Read-HappRoutingProfile ([IO.File]::ReadAllText((Join-Path $backup 'before.json')))
        Open-HappRoutingLink (ConvertTo-HappRoutingLink $profile)
        Write-C "Импортируйте прежний профиль в ту же подписку Happ и переподключите TUN." White
        Write-C "Исключения приложений, добавленные вручную, убираются в настройках Happ." Gray
    }
    elseif ($manifest.Kind -eq 'Zapret') {
        Restore-ZapretBackup $backup
        Write-C "[OK] Файлы и параметры службы восстановлены." Green
        Write-C "Если Zapret запускался через BAT, перезапустите его для применения." Gray
    }
}

function Show-Compatibility {
    while ($true) {
        Show-Header
        Write-C "Совместимость" Cyan
        Write-C "1. Happ TUN — исключения для прокси и инструкция для голоса" White
        Write-C "2. Flowseal Zapret — настроить выбранную папку" White
        Write-C "3. Отменить изменения из резервной копии" White
        Write-C "0. Назад" Gray
        $choice = Read-Host "Выберите действие"
        if ([string]::IsNullOrWhiteSpace($choice) -or $choice -eq '0') { return }
        try {
            switch ($choice) {
                '1' { Set-HappCompatibility }
                '2' { Set-ZapretCompatibility }
                '3' { Restore-Compatibility }
                default { continue }
            }
        } catch { Show-ActionError -ErrorRecord $_ "Настройки, копии и откат доступны в разделе совместимости." }
        Read-Host "Enter для продолжения" | Out-Null
    }
}

function Show-Help {
    Show-Header
    Write-C "Помощь и поддержка" Cyan
    Write-C "1. Discord отсутствует — выберите «Установить Discord»." White
    Write-C "2. Перестал работать после обновления — «Восстановить подключение»." White
    Write-C "3. Проблемы со входом — «Проверить соединение», затем «Сохранить отчёт»." White
    Write-C "Вход выполняется в Discord: пароль и 2FA либо QR-код с телефона." Gray
    Write-C "Для Happ TUN и Zapret откройте «Совместимость с Happ / Zapret»." Yellow
    Write-C "Telegram Web: 9 включает фикс, T/10 показывает статус, D/11 отключает его." White
    Write-C "Поддержка: @pesherkino_support" Cyan
}

function Show-About {
    Show-Header
    Write-C "Pesherkino VPN · Работаем ради вас" Cyan
    Write-C "Бот: https://t.me/pesherkino_bot" White
    Write-C "Новости: https://t.me/pesherkinonews" White
    Write-C "Сайт: https://cabinet.netherus.com" White
    Write-C "Поддержка: https://t.me/pesherkino_support" White
    Write-C "Подключение Discord использует Discord Drover." Gray
    Write-C "Оригинальный проект: https://github.com/hdrover/discord-drover" Gray
    Write-C "Telegram Web Fix: https://github.com/frdlss-prog/telegram-web-fix" Gray
}

function Test-TelegramIPv4 {
    param([string]$Ip)
    if ([string]::IsNullOrWhiteSpace($Ip) -or $Ip -notmatch '^\d{1,3}(\.\d{1,3}){3}$') { return $false }
    $parsed = $null
    return [System.Net.IPAddress]::TryParse($Ip, [ref]$parsed) -and
        $parsed.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork
}

function Get-TelegramManagedDomains {
    return @(
        "web.telegram.org", "webk.telegram.org", "weba.telegram.org",
        "telegram.me", "www.telegram.me", "t.me", "www.t.me",
        "kws2.web.telegram.org", "kws2-1.web.telegram.org", "kws4.web.telegram.org", "kws4-1.web.telegram.org",
        "zws2.web.telegram.org", "zws2-1.web.telegram.org", "zws4.web.telegram.org", "zws4-1.web.telegram.org",
        "venus.web.telegram.org", "venus-1.web.telegram.org", "pluto.web.telegram.org", "aurora.web.telegram.org",
        "vesta.web.telegram.org", "vesta-1.web.telegram.org", "flora.web.telegram.org"
    )
}

function Get-TelegramHostsPath {
    $path = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
    if ([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess) {
        $path = Join-Path $env:SystemRoot 'Sysnative\drivers\etc\hosts'
    }
    return $path
}

function Get-TelegramWebState {
    $hostsPath = Get-TelegramHostsPath
    $domainPattern = (@(Get-TelegramManagedDomains | ForEach-Object { [regex]::Escape([string]$_) }) -join '|')
    $mappingPattern = '^\s*(?<ip>\d{1,3}(?:\.\d{1,3}){3}|::1)\s+(?<domain>' + $domainPattern + ')\s*$'
    $mappedIps = New-Object System.Collections.Generic.List[string]
    $hasMarker = $false
    $inBlock = $false

    if (Test-Path -LiteralPath $hostsPath -PathType Leaf) {
        try {
            foreach ($line in [IO.File]::ReadAllLines($hostsPath)) {
                if ($line.Trim() -ieq '# telegram-web-fix') {
                    $hasMarker = $true
                    $inBlock = $true
                    continue
                }
                if ($inBlock -and $line -match $mappingPattern) {
                    $mappedIp = [string]$Matches.ip
                    $mappedDomain = [string]$Matches.domain
                    if ($mappedDomain -ieq 'web.telegram.org' -and (Test-TelegramIPv4 $mappedIp) -and -not $mappedIps.Contains($mappedIp)) {
                        $mappedIps.Add($mappedIp)
                    }
                    continue
                }
                $inBlock = $false
            }
        } catch {}
    }

    $configuredIp = $null
    if (Test-Path -LiteralPath $TelegramIpFile -PathType Leaf) {
        try {
            $candidate = ([string](Get-Content -LiteralPath $TelegramIpFile -TotalCount 1 -ErrorAction Stop)).Trim()
            if (Test-TelegramIPv4 $candidate) { $configuredIp = $candidate }
        } catch {}
    }

    $backupPath = Join-Path $TelegramBackupDir 'hosts.backup'
    $lastBackupPath = Join-Path $TelegramBackupDir 'hosts-last.backup'
    return [pscustomobject]@{
        HostsPath = $hostsPath
        HasMarker = $hasMarker
        IsActive = ($hasMarker -and $mappedIps.Count -gt 0)
        MappedIps = @($mappedIps)
        ConfiguredIp = $configuredIp
        CheckIp = $(if ($mappedIps.Count -gt 0) { $mappedIps[0] } else { $configuredIp })
        BackupPath = $backupPath
        HasBackup = (Test-Path -LiteralPath $backupPath -PathType Leaf)
        LastBackupPath = $lastBackupPath
        HasLastBackup = (Test-Path -LiteralPath $lastBackupPath -PathType Leaf)
    }
}

function ConvertFrom-TelegramIPv4Number {
    param([uint64]$Value)
    return '{0}.{1}.{2}.{3}' -f [int](($Value -shr 24) -band 255), [int](($Value -shr 16) -band 255), [int](($Value -shr 8) -band 255), [int]($Value -band 255)
}

function Get-TelegramCidrSamples {
    param([string]$Cidr)
    if ($Cidr -notmatch '^(\d{1,3}(?:\.\d{1,3}){3})/(\d{1,2})$') { return @() }
    $parts = @($Matches[1].Split('.') | ForEach-Object { [int]$_ })
    if (@($parts | Where-Object { $_ -gt 255 -or $_ -lt 0 }).Count -gt 0) { return @() }
    $prefix = [int]$Matches[2]
    if ($prefix -lt 8 -or $prefix -gt 32) { return @() }

    [uint64]$address = ([uint64]$parts[0] * 16777216) + ([uint64]$parts[1] * 65536) + ([uint64]$parts[2] * 256) + [uint64]$parts[3]
    $hostBits = 32 - $prefix
    [uint64]$size = [Math]::Pow(2, $hostBits)
    [uint64]$mask = [uint64]4294967295
    if ($hostBits -gt 0) { $mask = ([uint64]([uint64]4294967295 -shl $hostBits)) -band [uint64]4294967295 }
    [uint64]$network = $address -band $mask
    [uint64]$last = $network + $size - 1
    $offsets = New-Object 'System.Collections.Generic.HashSet[System.UInt64]'

    if ($size -le 2) {
        for ([uint64]$offset = 0; $offset -lt $size; $offset++) { [void]$offsets.Add($offset) }
    }
    else {
        foreach ($fixedOffset in @(1,2,5,10,15,20,30,40,50,60,70,80,90,100,120,150,200,250,300,400,500,600,700,800,900,1000,1500,2000,2500,3000)) {
            if ([uint64]$fixedOffset -lt ($size - 1)) { [void]$offsets.Add([uint64]$fixedOffset) }
        }
        $sampleCount = [Math]::Min(40, [int]($size - 2))
        for ($sample = 0; $sample -lt $sampleCount; $sample++) {
            [uint64]$offset = 1 + [Math]::Floor((($size - 2) * $sample) / [double]$sampleCount)
            [void]$offsets.Add($offset)
        }
        [void]$offsets.Add([uint64]($size - 2))
    }

    $result = New-Object System.Collections.Generic.List[string]
    foreach ($offset in @($offsets | Sort-Object)) {
        [uint64]$value = $network + [uint64]$offset
        if ($value -ge $network -and $value -le $last) { $result.Add((ConvertFrom-TelegramIPv4Number $value)) }
    }
    return @($result)
}

function Add-TelegramCandidate {
    param(
        [System.Collections.Generic.List[string]]$List,
        [System.Collections.Generic.HashSet[string]]$Seen,
        [string]$Ip
    )
    $Ip = ([string]$Ip).Trim()
    if ((Test-TelegramIPv4 $Ip) -and $Seen.Add($Ip)) { $List.Add($Ip) }
}

function Get-TelegramCandidates {
    New-Item -ItemType Directory -Path $TelegramLocalDir -Force | Out-Null
    $candidateList = New-Object System.Collections.Generic.List[string]
    $seen = New-Object 'System.Collections.Generic.HashSet[string]'
    $cached = @()
    $cacheFresh = $false

    if (Test-Path -LiteralPath $TelegramCandidatesFile -PathType Leaf) {
        try {
            $cached = @(Get-Content -LiteralPath $TelegramCandidatesFile -ErrorAction Stop | Where-Object { Test-TelegramIPv4 ([string]$_) })
            $cacheFresh = (@($cached).Count -gt 0) -and ((Get-Item -LiteralPath $TelegramCandidatesFile).LastWriteTimeUtc -gt [DateTime]::UtcNow.AddHours(-24))
        } catch { $cached = @() }
    }

    $refreshed = $false
    $source = "кэш IP"
    if (-not $cacheFresh) {
        Write-C "Обновляю список IP Telegram (кэш старше 24 часов или отсутствует)..." Gray
        $oldTls = [Net.ServicePointManager]::SecurityProtocol
        $cidrText = $null
        $sourceUrls = @(
            "https://core.telegram.org/resources/cidr.txt",
            "https://raw.githubusercontent.com/fernvenue/telegram-cidr-list/master/CIDR.txt"
        )
        try {
            [Net.ServicePointManager]::SecurityProtocol = $oldTls -bor [Net.SecurityProtocolType]::Tls12
            foreach ($url in $sourceUrls) {
                try {
                    $response = Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 10 -Method Get -ErrorAction Stop
                    $text = [string]$response.Content
                    $rows = @($text -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '^\d{1,3}(?:\.\d{1,3}){3}/\d{1,2}$' })
                    if ($rows.Count -gt 0) { $cidrText = $text; $source = $url; break }
                } catch {}
            }
        }
        finally { [Net.ServicePointManager]::SecurityProtocol = $oldTls }

        if ($cidrText) {
            $fresh = New-Object 'System.Collections.Generic.HashSet[string]'
            foreach ($row in ($cidrText -split "`r?`n")) {
                foreach ($ip in @(Get-TelegramCidrSamples ([string]$row.Trim()))) { [void]$fresh.Add([string]$ip) }
            }
            if ($fresh.Count -gt 0) {
                $cached = @($fresh | Sort-Object)
                $header = "# Refreshed from $source at $([DateTime]::UtcNow.ToString('yyyy-MM-dd HH:mm:ss')) UTC"
                $cacheLines = @($header) + @($cached)
                [IO.File]::WriteAllLines($TelegramCandidatesFile, [string[]]$cacheLines, [System.Text.UTF8Encoding]::new($false))
                $refreshed = $true
                Write-C ("Список обновлён: {0} кандидатов." -f $cached.Count) Green
            }
        }
        if (-not $refreshed -and $cached.Count -gt 0) {
            Write-C "Список не удалось обновить; использую сохранённый кэш." Yellow
        }
        elseif (-not $refreshed) {
            Write-C "Список не удалось загрузить; проверю встроенные адреса Telegram." Yellow
        }
    }
    elseif ($cacheFresh) {
        Write-C ("Список IP актуален ({0} адресов, обновлён за последние 24 часа)." -f $cached.Count) Gray
    }

    $previousIp = $null
    if (Test-Path -LiteralPath $TelegramIpFile -PathType Leaf) {
        try { $previousIp = ([string](Get-Content -LiteralPath $TelegramIpFile -TotalCount 1)).Trim() } catch {}
    }
    Add-TelegramCandidate $candidateList $seen $previousIp

    try {
        foreach ($record in @(Resolve-DnsName -Name "web.telegram.org" -Type A -DnsOnly -ErrorAction Stop)) {
            Add-TelegramCandidate $candidateList $seen ([string]$record.IPAddress)
        }
    } catch {}

    foreach ($ip in @(
        "149.154.167.220", "149.154.167.91", "149.154.167.51", "149.154.175.100",
        "91.108.56.130", "149.154.167.99", "149.154.175.50", "149.154.175.209",
        "149.154.170.96", "149.154.167.40", "149.154.167.50", "149.154.168.98",
        "149.154.172.98", "91.108.56.100", "91.108.56.181", "185.76.151.43"
    )) { Add-TelegramCandidate $candidateList $seen $ip }
    foreach ($ip in $cached) { Add-TelegramCandidate $candidateList $seen ([string]$ip) }

    return [pscustomobject]@{ Candidates = @($candidateList); Refreshed = $refreshed; Source = $source }
}

function Find-TelegramWebIp {
    param([string[]]$Candidates)
    if (-not $Candidates -or $Candidates.Count -eq 0) { return $null }
    $parallel = [Math]::Min(24, $Candidates.Count)
    $probeScript = @'
param([string]$Ip, [int]$TcpTimeoutMs, [int]$TlsTimeoutMs)
$client = $null
$ssl = $null
try {
    $client = [System.Net.Sockets.TcpClient]::new()
    $connect = $client.BeginConnect($Ip, 443, $null, $null)
    if (-not $connect.AsyncWaitHandle.WaitOne($TcpTimeoutMs)) { return }
    $client.EndConnect($connect)
    if (-not $client.Connected) { return }
    $ssl = New-Object System.Net.Security.SslStream($client.GetStream(), $false)
    $authenticate = $ssl.BeginAuthenticateAsClient('web.telegram.org', $null, $null)
    if (-not $authenticate.AsyncWaitHandle.WaitOne($TlsTimeoutMs)) { return }
    $ssl.EndAuthenticateAsClient($authenticate)
    if ($ssl.IsAuthenticated) { $Ip }
} catch {} finally {
    try { if ($null -ne $ssl) { $ssl.Dispose() } } catch {}
    try { if ($null -ne $client) { $client.Dispose() } } catch {}
}
'@
    $pool = [RunspaceFactory]::CreateRunspacePool(1, $parallel)
    $pool.Open()
    $found = $null
    try {
        for ($offset = 0; $offset -lt $Candidates.Count -and -not $found; $offset += $parallel) {
            $batchEnd = [Math]::Min($offset + $parallel, $Candidates.Count)
            $running = New-Object System.Collections.ArrayList
            for ($i = $offset; $i -lt $batchEnd; $i++) {
                $worker = [PowerShell]::Create()
                $worker.RunspacePool = $pool
                $null = $worker.AddScript($probeScript).AddArgument([string]$Candidates[$i]).AddArgument(1200).AddArgument(3500)
                $handle = $worker.BeginInvoke()
                [void]$running.Add([pscustomobject]@{ Ip = [string]$Candidates[$i]; Worker = $worker; Handle = $handle })
            }
            while (@($running | Where-Object { -not $_.Handle.IsCompleted }).Count -gt 0) { Start-Sleep -Milliseconds 100 }
            foreach ($entry in $running) {
                try {
                    $result = @($entry.Worker.EndInvoke($entry.Handle))
                    if (-not $found -and $result.Count -gt 0 -and [string]$result[0] -eq $entry.Ip) { $found = $entry.Ip }
                } catch {} finally { $entry.Worker.Dispose() }
            }
            if (-not $found) { Write-C ("Проверено {0} из {1} IP-адресов..." -f $batchEnd, $Candidates.Count) Gray }
        }
    }
    finally { $pool.Close(); $pool.Dispose() }
    return $found
}

function Apply-TelegramWebHosts {
    param([string]$Ip)
    $domains = @(Get-TelegramManagedDomains)
    $payload = @{ Ip = $Ip; Domains = $domains; BackupDir = $TelegramBackupDir } | ConvertTo-Json -Compress
    $payloadBase64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($payload))
    $elevatedScript = @'
$ErrorActionPreference = 'Stop'
$payload = ConvertFrom-Json ([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('__TELEGRAM_PAYLOAD__')))
$hostsPath = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
if ([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess) {
    $hostsPath = Join-Path $env:SystemRoot 'Sysnative\drivers\etc\hosts'
}
$marker = '# telegram-web-fix'
$domainPattern = (@($payload.Domains | ForEach-Object { [regex]::Escape([string]$_) }) -join '|')
$ourLine = '^\s*(?:\d{1,3}(?:\.\d{1,3}){3}|::1)\s+(?:' + $domainPattern + ')\s*$'
if (-not (Test-Path -LiteralPath $hostsPath)) { [IO.File]::WriteAllText($hostsPath, '') }
New-Item -ItemType Directory -Path ([string]$payload.BackupDir) -Force | Out-Null
Copy-Item -LiteralPath $hostsPath -Destination (Join-Path ([string]$payload.BackupDir) 'hosts-last.backup') -Force
if (-not (Test-Path -LiteralPath (Join-Path ([string]$payload.BackupDir) 'hosts.backup'))) {
    Copy-Item -LiteralPath $hostsPath -Destination (Join-Path ([string]$payload.BackupDir) 'hosts.backup') -Force
}
$encoding = [Text.UTF8Encoding]::new($false, $true)
$bytes = [IO.File]::ReadAllBytes($hostsPath)
if ($bytes.Length -ge 3 -and $bytes[0] -eq 239 -and $bytes[1] -eq 187 -and $bytes[2] -eq 191) { $encoding = [Text.UTF8Encoding]::new($true) }
elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 255 -and $bytes[1] -eq 254) { $encoding = [Text.UnicodeEncoding]::new($false, $true) }
elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 254 -and $bytes[1] -eq 255) { $encoding = [Text.UnicodeEncoding]::new($true, $true) }
else {
    try { $null = $encoding.GetString($bytes) }
    catch { $encoding = [Text.Encoding]::Default }
}
$lines = New-Object System.Collections.Generic.List[string]
if ($bytes.Length -gt 0) { foreach ($line in [IO.File]::ReadAllLines($hostsPath, $encoding)) { $lines.Add([string]$line) } }
$kept = New-Object System.Collections.Generic.List[string]
$inBlock = $false
foreach ($line in $lines) {
    if ($line.Trim() -eq $marker) { $inBlock = $true; continue }
    if ($inBlock -and $line -match $ourLine) { continue }
    $inBlock = $false
    $kept.Add($line)
}
if ($kept.Count -gt 0 -and $kept[$kept.Count - 1] -ne '') { $kept.Add('') }
$kept.Add($marker)
foreach ($domain in $payload.Domains) { $kept.Add(([string]$payload.Ip) + ' ' + [string]$domain) }
foreach ($domain in $payload.Domains) { $kept.Add('::1 ' + [string]$domain) }
[IO.File]::WriteAllLines($hostsPath, $kept.ToArray(), $encoding)
try { & (Join-Path $env:SystemRoot 'System32\ipconfig.exe') /flushdns | Out-Null } catch {}
'@
    $elevatedScript = $elevatedScript.Replace('__TELEGRAM_PAYLOAD__', $payloadBase64)
    $encodedCommand = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($elevatedScript))
    $powerShellPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $process = Start-Process -FilePath $powerShellPath -ArgumentList @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-EncodedCommand', $encodedCommand) -Verb RunAs -WindowStyle Hidden -Wait -PassThru
    if ($process.ExitCode -ne 0) { throw "Запись hosts завершилась с кодом $($process.ExitCode)." }
}

function Remove-TelegramWebHosts {
    $domains = @(Get-TelegramManagedDomains)
    $payload = @{ Domains = $domains; BackupDir = $TelegramBackupDir } | ConvertTo-Json -Compress
    $payloadBase64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($payload))
    $elevatedScript = @'
$ErrorActionPreference = 'Stop'
try {
    $payload = ConvertFrom-Json ([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('__TELEGRAM_PAYLOAD__')))
    $hostsPath = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
    if ([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess) {
        $hostsPath = Join-Path $env:SystemRoot 'Sysnative\drivers\etc\hosts'
    }
    if (-not (Test-Path -LiteralPath $hostsPath -PathType Leaf)) { throw 'Файл hosts не найден.' }

    $marker = '# telegram-web-fix'
    $domainPattern = (@($payload.Domains | ForEach-Object { [regex]::Escape([string]$_) }) -join '|')
    $managedLine = '^\s*(?:\d{1,3}(?:\.\d{1,3}){3}|::1)\s+(?:' + $domainPattern + ')\s*$'
    $bytes = [IO.File]::ReadAllBytes($hostsPath)
    $encoding = [Text.UTF8Encoding]::new($false, $true)
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 239 -and $bytes[1] -eq 187 -and $bytes[2] -eq 191) { $encoding = [Text.UTF8Encoding]::new($true) }
    elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 255 -and $bytes[1] -eq 254) { $encoding = [Text.UnicodeEncoding]::new($false, $true) }
    elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 254 -and $bytes[1] -eq 255) { $encoding = [Text.UnicodeEncoding]::new($true, $true) }
    else {
        try { $null = $encoding.GetString($bytes) }
        catch { $encoding = [Text.Encoding]::Default }
    }

    $lines = New-Object System.Collections.Generic.List[string]
    if ($bytes.Length -gt 0) { foreach ($line in [IO.File]::ReadAllLines($hostsPath, $encoding)) { $lines.Add([string]$line) } }
    $kept = New-Object System.Collections.Generic.List[string]
    $inBlock = $false
    $removed = 0
    foreach ($line in $lines) {
        if ($line.Trim() -ieq $marker) { $inBlock = $true; $removed++; continue }
        if ($inBlock -and $line -match $managedLine) { $removed++; continue }
        $inBlock = $false
        $kept.Add($line)
    }

    if ($removed -gt 0) {
        New-Item -ItemType Directory -Path ([string]$payload.BackupDir) -Force | Out-Null
        Copy-Item -LiteralPath $hostsPath -Destination (Join-Path ([string]$payload.BackupDir) 'hosts-last.backup') -Force
        [IO.File]::WriteAllLines($hostsPath, $kept.ToArray(), $encoding)
        try { & (Join-Path $env:SystemRoot 'System32\ipconfig.exe') /flushdns | Out-Null } catch {}
    }
    exit 0
}
catch { exit 1 }
'@
    $elevatedScript = $elevatedScript.Replace('__TELEGRAM_PAYLOAD__', $payloadBase64)
    $encodedCommand = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($elevatedScript))
    $powerShellPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $process = Start-Process -FilePath $powerShellPath -ArgumentList @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-EncodedCommand', $encodedCommand) -Verb RunAs -WindowStyle Hidden -Wait -PassThru
    if ($process.ExitCode -ne 0) { throw "Отключение Telegram Web Fix завершилось с кодом $($process.ExitCode)." }
}

function Show-TelegramWebStatus {
    Show-Header
    Write-C "Telegram Web · состояние фикса" Cyan
    try {
        $state = Get-TelegramWebState
        if ($state.IsActive) {
            Write-C ("Статус: активен · hosts направляет web.telegram.org на " + ($state.MappedIps -join ', ')) Green
        }
        elseif ($state.HasMarker) {
            Write-C "Статус: блок фикса найден, но запись web.telegram.org отсутствует или повреждена." Yellow
        }
        else {
            Write-C "Статус: отключён · помеченный блок в hosts не найден." Gray
        }

        if ($state.ConfiguredIp) { Write-C ("Последний сохранённый IP: " + $state.ConfiguredIp) Gray }
        if ($state.CheckIp) {
            $checkSource = if ($state.MappedIps.Count -gt 0) { "из hosts" } else { "из локального файла настроек" }
            Write-C ("Проверяю TCP :443 и TLS для " + $state.CheckIp + " (" + $checkSource + ")...") Gray
            $verifiedIp = Find-TelegramWebIp -Candidates @([string]$state.CheckIp)
            if ($verifiedIp) { Write-C "Проверка пройдена: TCP :443 и TLS доступны." Green }
            else { Write-C "Проверка не пройдена: IP сейчас не отвечает на TCP :443 или TLS." Red }
        }
        else { Write-C "Проверка IP пропущена: адрес фикса ещё не сохранён." Gray }

        if ($state.HasBackup) { Write-C ("Исходная резервная копия hosts: " + $state.BackupPath) Gray }
        else { Write-C ("Исходная резервная копия пока не создана: " + $state.BackupPath) Gray }
        if ($state.HasLastBackup) { Write-C ("Копия hosts перед последним изменением: " + $state.LastBackupPath) Gray }
    }
    catch { Show-ActionError -ErrorRecord $_ "Повторите проверку. Если ошибка сохранится, сохраните диагностический отчёт." }
}

function Disable-TelegramWebFix {
    Show-Header
    Write-C "Telegram Web · отключение фикса" Cyan
    try {
        $state = Get-TelegramWebState
        if (-not $state.HasMarker) {
            Write-C "Помеченный блок не найден; файл hosts не изменён." Gray
            if ($state.HasBackup) { Write-C ("Резервная копия hosts: " + $state.BackupPath) Gray }
            else { Write-C ("Резервная копия не найдена: " + $state.BackupPath) Gray }
            return
        }

        Write-C "Удаляю только записи внутри блока # telegram-web-fix. Остальные строки hosts сохранятся." Gray
        if (-not (Test-CompatibilityAdmin)) { Write-C "Windows запросит подтверждение администратора для изменения hosts." Yellow }
        Remove-TelegramWebHosts
        $after = Get-TelegramWebState
        if ($after.HasMarker) { throw "Помеченный блок остался в hosts. Проверьте права доступа к файлу: $($after.HostsPath)" }
        Write-C "[OK] Telegram Web Fix отключён, DNS-кэш сброшен." Green
        Write-C ("Исходная резервная копия hosts: " + $after.BackupPath) Gray
        Write-C ("Копия hosts перед отключением: " + $after.LastBackupPath) Gray
    }
    catch {
        $message = [string]$_.Exception.Message
        if ($message -match '(?i)user.?canceled|cancelled|отмен') {
            Write-C "Запрос прав администратора отменён. Hosts не изменён." Yellow
        }
        else { Show-ActionError -Message $message -ErrorRecord $_ "Повторите действие и подтвердите запрос UAC. Файл hosts сохраняется в резервную копию перед изменением." }
    }
}

function Set-TelegramWebFix {
    Show-Header
    Write-C "Telegram Web · автоматическая настройка" Cyan
    try {
        $state = Get-TelegramCandidates
        if (-not $state.Candidates -or $state.Candidates.Count -eq 0) { throw "Не удалось получить список адресов Telegram." }
        Write-C "Ищу IP, где проходит TCP :443 и проверка TLS web.telegram.org..." Gray
        $ip = Find-TelegramWebIp -Candidates $state.Candidates
        if (-not $ip) { throw "Рабочий IP не найден. Файл hosts не изменён; попробуйте позже или подключитесь к другой сети." }
        New-Item -ItemType Directory -Path $TelegramLocalDir -Force | Out-Null
        [IO.File]::WriteAllText($TelegramIpFile, $ip + "`r`n", [System.Text.UTF8Encoding]::new($false))
        Write-C ("Нашёл рабочий IP: " + $ip) Green
        if (-not (Test-CompatibilityAdmin)) { Write-C "Windows запросит подтверждение администратора для записи hosts." Yellow }
        Apply-TelegramWebHosts -Ip $ip
        Write-C "[OK] Telegram Web Fix включён. Hosts сохранён с резервной копией." Green
        Write-C "Как пользоваться:" Cyan
        Write-C "1. Откройте https://web.telegram.org/k/ или https://web.telegram.org/a/." White
        Write-C "2. Войдите по QR-коду или номеру телефона; для обновления страницы нажмите Ctrl+F5." White
        Write-C "3. Чтобы обновить IP, снова выберите «Починить Telegram Web» в меню." Gray
        Write-C ("Резервная копия исходного hosts: %LOCALAPPDATA%\Pesherkino\TelegramWebFix\backup\hosts.backup") Gray
    }
    catch {
        $message = [string]$_.Exception.Message
        if ($message -match '(?i)user.?canceled|cancelled|отмен') {
            Write-C "Запрос прав администратора отменён. Hosts не изменён." Yellow
        }
        else {
            Show-ActionError -Message $message -ErrorRecord $_ -Advice "Если Windows не дала разрешение на запись hosts, повторите действие и подтвердите запрос UAC."
        }
    }
}

function Split-TuiText {
    param([string]$Text, [int]$Width)
    $Text = $Text -replace '[\r\n\t]', ' '
    $Width = [Math]::Max(1,$Width)
    while ($Text.Length -gt $Width) {
        $break = $Text.LastIndexOf(' ', $Width - 1, $Width)
        if ($break -le 0) { $break = $Width }
        $Text.Substring(0,$break)
        $Text = $Text.Substring($break).TrimStart()
    }
    $Text
}

function Write-TuiLine {
    param([string]$Text = "", [ConsoleColor]$Color = [ConsoleColor]::Gray, [int]$Width = 64)
    foreach ($line in @(Split-TuiText -Text $Text -Width $Width)) {
        Write-Host "│ " -NoNewline -ForegroundColor DarkGray
        if ($Color -eq $script:Accent) { Write-Accent $line.PadRight($Width) -NoNewline }
        else { Write-Host $line.PadRight($Width) -NoNewline -ForegroundColor $Color }
        Write-Host " │" -ForegroundColor DarkGray
    }
}

function Write-TuiStatus {
    param([string]$Name, [string]$Value, [ConsoleColor]$ValueColor, [int]$Width = 64)
    Write-TuiLine -Text (("  " + $Name + ": ").PadRight(16) + $Value) -Color $ValueColor -Width $Width
}

function Get-MenuItems {
    param([object]$Snapshot)
    return @(
        [pscustomobject]@{ Key = "1"; Label = $Snapshot.PrimaryLabel; Hint = $Snapshot.PrimaryHint; Action = $Snapshot.PrimaryAction },
        [pscustomobject]@{ Key = "2"; Label = "Восстановить подключение"; Hint = "Если Discord перестал работать"; Action = "Repair" },
        [pscustomobject]@{ Key = "3"; Label = "Проверить соединение"; Hint = "Прокси, API и сервер загрузки"; Action = "Status" },
        [pscustomobject]@{ Key = "4"; Label = "Выгрузить логи для поддержки"; Hint = "Создать архив и получить ссылку"; Action = "Report" },
        [pscustomobject]@{ Key = "P"; FallbackKey = "12"; Label = "Выбрать прокси-сервер"; Hint = "Проверить серверы и выбрать вручную"; Action = "ProxySelect" },
        [pscustomobject]@{ Key = "E"; FallbackKey = "13"; Label = "Выбрать ядро Discord Fix"; Hint = "Drover / Droute"; Action = "EngineSelect" },
        [pscustomobject]@{ Key = "C"; FallbackKey = "14"; Label = "Проверить установленное ядро"; Hint = "Определить по файлам и исправить header"; Action = "EngineCheck" },
        [pscustomobject]@{ Key = "5"; Label = "Помощь и поддержка"; Hint = ""; Action = "Help" },
        [pscustomobject]@{ Key = "6"; Label = "О Pesherkino"; Hint = ""; Action = "About" },
        [pscustomobject]@{ Key = "7"; Label = "Удалить подключение"; Hint = "Сам Discord останется"; Action = "Uninstall" },
        [pscustomobject]@{ Key = "8"; Label = "Совместимость с Happ / Zapret"; Hint = "Исключения, резервные копии и откат"; Action = "Compatibility" },
        [pscustomobject]@{ Key = "9"; Label = "Починить Telegram Web"; Hint = "Подобрать рабочий IP и обновить hosts"; Action = "TelegramFix" },
        [pscustomobject]@{ Key = "T"; FallbackKey = "10"; Label = "Статус Telegram Web"; Hint = "Проверить запись hosts и доступность IP"; Action = "TelegramStatus" },
        [pscustomobject]@{ Key = "D"; FallbackKey = "11"; Label = "Отключить Telegram Web Fix"; Hint = "Удалить только свой блок из hosts"; Action = "TelegramDisable" },
        [pscustomobject]@{ Key = "0"; Label = "Выход"; Hint = ""; Action = "Exit" }
    )
}

function Write-TuiSeparator {
    param([int]$Width = 64)
    Write-Host ("├" + ("─" * ($Width + 2)) + "┤") -ForegroundColor DarkGray
}

function Write-TuiOption {
    param([object]$Item, [bool]$Selected, [int]$Width = 64)
    $marker = if ($Selected) { "›" } else { " " }
    $prefix = " $marker [$($Item.Key)] "
    $first = $true
    foreach ($line in @(Split-TuiText $Item.Label ($Width - $prefix.Length))) {
        $text = if ($first) { $prefix + $line } else { (" " * $prefix.Length) + $line }
        $first = $false
        Write-Host "│ " -NoNewline -ForegroundColor DarkGray
        if ($Selected) {
            if ($script:UseAnsi) {
                $esc = [char]27
                Write-Host ("${esc}[48;2;52;39;25m${esc}[38;2;255;171;88m" + $text.PadRight($Width) + "${esc}[0m") -NoNewline
            }
            else { Write-Host $text.PadRight($Width) -NoNewline -ForegroundColor Yellow -BackgroundColor DarkGray }
        }
        else { Write-Host $text.PadRight($Width) -NoNewline -ForegroundColor Gray }
        Write-Host " │" -ForegroundColor DarkGray
    }
    if ($Item.Hint) { Write-TuiLine -Text ((" " * $prefix.Length) + $Item.Hint) -Width $Width -Color DarkGray }
}

function Write-PromoBlock {
    param([switch]$Framed, [int]$Width = 64)
    $title = " PESHERKINO VPN · Работаем ради вас"
    $offer = " Подключиться: https://t.me/pesherkino_bot"
    $support = " Поддержка: @pesherkino_support"
    if ($Framed) {
        Write-Accent ("├" + ("─" * ($Width + 2)) + "┤")
        Write-TuiLine $title $script:Accent $Width
        Write-TuiLine $offer White $Width
        Write-TuiLine $support Gray $Width
    }
    else {
        Write-Accent ("─" * (Get-TuiWidth))
        Write-Accent $title.Trim()
        Write-Host $offer.Trim() -ForegroundColor White
        Write-Host $support.Trim() -ForegroundColor Gray
        Write-Accent ("─" * (Get-TuiWidth))
    }
}

function Draw-MainMenu {
    param([int]$Selected, [object]$Snapshot)
    Clear-Host
    $w = Get-TuiWidth
    $items = @(Get-MenuItems $Snapshot)
    # Fit a standard 80x24 terminal; detailed hints remain in Help.
    try {
        if ([Console]::WindowHeight -gt 0 -and [Console]::WindowHeight -lt 32) {
            for ($i = 0; $i -lt $items.Count; $i++) { $items[$i].Hint = "" }
        }
    } catch {}
    Write-Host ("╭" + ("─" * ($w + 2)) + "╮") -ForegroundColor DarkGray
    Write-TuiLine " PESHERKINO FIX" $script:Accent $w
    Write-Host ("├" + ("─" * ($w + 2)) + "┤") -ForegroundColor DarkGray
    Write-TuiStatus "Прокси" $Snapshot.ProxyState $Snapshot.ProxyColor $w
    Write-TuiStatus "Discord" $Snapshot.DiscordState $Snapshot.DiscordColor $w
    Write-TuiStatus "Telegram Web Fix" $Snapshot.TelegramWebState $Snapshot.TelegramWebColor $w
    Write-TuiStatus "Подключение" $Snapshot.DroverState $Snapshot.DroverColor $w
    Write-TuiStatus "Windows" $Snapshot.SystemState $Snapshot.SystemColor $w
    Write-TuiStatus "Сеть / DNS" $Snapshot.NetworkState $Snapshot.NetworkColor $w
    Write-Host ("├" + ("─" * ($w + 2)) + "┤") -ForegroundColor DarkGray
    $rows = @()
    for ($i = 0; $i -lt $items.Count; $i++) {
        if ($items[$i].Key -in @("5","7","9","0")) { Write-TuiSeparator $w }
        $top = $null
        try { $top = [Console]::CursorTop } catch {}
        $rows += $top
        Write-TuiOption $items[$i] ($i -eq $Selected) $w
    }
    Write-Host ("├" + ("─" * ($w + 2)) + "┤") -ForegroundColor DarkGray
    Write-TuiLine " ↑ ↓ / W S · Enter · Esc · R обновить · выбор цифрой, T или D" DarkGray $w
    Write-PromoBlock -Framed -Width $w
    Write-Host ("╰" + ("─" * ($w + 2)) + "╯") -ForegroundColor DarkGray
    $end = $null
    try { $end = [Console]::CursorTop } catch {}
    $script:MenuLayout = [pscustomobject]@{ Rows = $rows; End = $end; Width = $w; Items = $items }
}

function Update-MenuSelection {
    param([int]$Previous, [int]$Selected)
    try {
        $layout = $script:MenuLayout
        if (-not $layout -or $null -eq $layout.End -or $layout.Width -ne (Get-TuiWidth)) { return $false }
        foreach ($index in @($Previous,$Selected)) {
            if ($null -eq $layout.Rows[$index]) { return $false }
            [Console]::SetCursorPosition(0,$layout.Rows[$index])
            Write-TuiOption $layout.Items[$index] ($index -eq $Selected) $layout.Width
        }
        [Console]::SetCursorPosition(0,$layout.End)
        return $true
    }
    catch { return $false }
}

function Wait-TuiKey {
    Write-Host ""
    Write-Host "Нажмите любую клавишу, чтобы вернуться в меню..." -ForegroundColor Gray
    try { [void][Console]::ReadKey($true) } catch { Read-Host "Enter для продолжения" | Out-Null }
}

function Invoke-MenuAction {
    param([string]$Action)
    $script:AutoUploadAttempted = $false
    switch ($Action) {
        "InstallDiscord" { Install-DiscordAndDrover }
        "Install" { Deploy-Drover -Mode Install | Out-Null }
        "Repair" { Deploy-Drover -Mode Repair | Out-Null }
        "Launch" { Show-Header; Start-DiscordForLogin }
        "Status" { Show-Status }
        "Report" { Show-Header; Send-DiagnosticReport -Reason "Ручная выгрузка из меню" | Out-Null }
        "Help" { Show-Help }
        "About" { Show-About }
        "Compatibility" { Show-Compatibility }
        "Happ" { Set-HappCompatibility }
        "Zapret" { Set-ZapretCompatibility }
        "TelegramFix" { Set-TelegramWebFix }
        "TelegramStatus" { Show-TelegramWebStatus }
        "TelegramDisable" { Disable-TelegramWebFix }
        "ProxySelect" { Select-ProxyServer }
        "EngineSelect" { Select-DiscordEngine }
        "EngineCheck" { Test-InstalledDiscordEngine }
        "Uninstall" { Uninstall-PesherkinoDiscord }
    }
}

function Show-FallbackMenu {
    while ($true) {
        Show-Header
        $snapshot = Get-MenuSnapshot
        Write-C ("Прокси: " + $snapshot.ProxyState) $snapshot.ProxyColor
        Write-C ("Discord: " + $snapshot.DiscordState + "; Telegram Web Fix: " + $snapshot.TelegramWebState + "; подключение: " + $snapshot.DroverState) White
        Write-C ("Windows: " + $snapshot.SystemState + "; сеть/DNS: " + $snapshot.NetworkState) $snapshot.NetworkColor
        $items = @(Get-MenuItems $snapshot)
        foreach ($item in $items) {
            if ($item.Key -in @("5","7","9","0")) { Write-C ("─" * (Get-TuiWidth)) DarkGray }
            $displayKey = if ($item.FallbackKey) { $item.FallbackKey } else { $item.Key }
            Write-C ($displayKey + ". " + $item.Label) White
        }
        Write-C "R. Обновить состояние" Gray
        Write-PromoBlock
        $choice = Read-Host "Выберите действие"
        # Read-Host returns an empty value at EOF when stdin is redirected.
        if ($null -eq $choice -or ([Console]::IsInputRedirected -and [string]::IsNullOrEmpty($choice))) { return }
        if ($choice -ieq "r") { $null = Get-MenuSnapshot -RefreshNetwork; continue }
        $item = $items | Where-Object { $_.Key -eq $choice -or $_.FallbackKey -eq $choice } | Select-Object -First 1
        if (-not $item) { continue }
        if ($item.Action -eq "Exit") { return }
        try { Invoke-MenuAction $item.Action } catch { Show-ActionError -ErrorRecord $_ }
        Read-Host "Enter для продолжения" | Out-Null
    }
}

function Show-Menu {
    $selected = 0
    try {
        $null = [Console]::KeyAvailable
        if ([Console]::IsInputRedirected -or [Console]::WindowWidth -lt 70 -or [Console]::WindowHeight -lt 29) { throw "Use text menu" }
    }
    catch { Show-FallbackMenu; return }
    $cursorVisible = $true
    try { $cursorVisible = [Console]::CursorVisible; [Console]::CursorVisible = $false } catch {}
    try {
        Show-Header
        Write-Host "Проверяю подключение..." -ForegroundColor Gray
        $snapshot = Get-MenuSnapshot
        Draw-MainMenu $selected $snapshot
        while ($true) {
            try { $key = [Console]::ReadKey($true) } catch { Show-FallbackMenu; return }
            $items = @(Get-MenuItems $snapshot)
            $previous = $selected
            $execute = $false
            switch ([string]$key.Key) {
                "UpArrow" { $selected = ($selected + $items.Count - 1) % $items.Count }
                "W" { $selected = ($selected + $items.Count - 1) % $items.Count }
                "DownArrow" { $selected = ($selected + 1) % $items.Count }
                "S" { $selected = ($selected + 1) % $items.Count }
                "Escape" { return }
                "R" { $snapshot = Get-MenuSnapshot -RefreshNetwork; Draw-MainMenu $selected $snapshot }
                "Enter" { $execute = $true }
                default {
                    for ($i = 0; $i -lt $items.Count; $i++) {
                        if (([string]$key.Key -ieq $items[$i].Key) -or ([string]$key.KeyChar -ieq $items[$i].Key)) { $selected = $i; $execute = $true; break }
                    }
                }
            }
            if ($execute) {
                if ($items[$selected].Action -eq "Exit") { return }
                try { [Console]::CursorVisible = $true } catch {}
                try { Invoke-MenuAction $items[$selected].Action } catch { Show-ActionError -ErrorRecord $_ }
                Wait-TuiKey
                try { [Console]::CursorVisible = $false } catch {}
                $snapshot = Get-MenuSnapshot
                Draw-MainMenu $selected $snapshot
            }
            elseif ($previous -ne $selected) {
                if (-not (Update-MenuSelection $previous $selected)) { Draw-MainMenu $selected $snapshot }
            }
        }
    }
    finally { try { [Console]::CursorVisible = $cursorVisible } catch {} }
}

try {
    $script:AutoUploadAttempted = $false
    if ($Action -eq "Menu") {
        Test-InstalledDiscordEngine -Startup
    }
    switch ($Action) {
        "Install" { Deploy-Drover -Mode Install | Out-Null }
        "InstallDiscord" { Install-DiscordAndDrover }
        "Repair" { Deploy-Drover -Mode Repair | Out-Null }
        "Uninstall" { Uninstall-PesherkinoDiscord }
        "Status" { Show-Status }
        "Report" { Send-DiagnosticReport -Reason "Ручная выгрузка из команды" | Out-Null }
        "Help" { Show-Help }
        "About" { Show-About }
        "Compatibility" { Show-Compatibility }
        "Happ" { Set-HappCompatibility }
        "Zapret" { Set-ZapretCompatibility }
        "TelegramFix" { Set-TelegramWebFix }
        "TelegramStatus" { Show-TelegramWebStatus }
        "TelegramDisable" { Disable-TelegramWebFix }
        "ProxySelect" { Select-ProxyServer }
        "EngineSelect" { Select-DiscordEngine }
        "EngineCheck" { Test-InstalledDiscordEngine }
        default { Show-Menu }
    }
}
catch {
    Show-ActionError -ErrorRecord $_ -Advice "Произошла непредвиденная ошибка. Подробный стек вызовов включён в архив диагностики."
}
finally {
    try {
        if ($null -ne $script:OriginalBackground) { $Host.UI.RawUI.BackgroundColor = $script:OriginalBackground }
        if ($null -ne $script:OriginalForeground) { $Host.UI.RawUI.ForegroundColor = $script:OriginalForeground }
    } catch {}
}
) { throw "Beacon вернул неожиданный ответ: $(Protect-ReportText $url)" }
        $script:SupportUploadUrl = $url
        Write-C "[OK] Диагностический архив загружен. Ссылка действует около 24 часов:" Green
        Write-C $url White
        Write-C "Отправьте ссылку в @pesherkino_support. Локальная копия: $zipPath" Gray
        return $url
    }
    catch {
        Add-DiagnosticError -ErrorRecord $_ -Context "Не удалось загрузить диагностический архив на beacon.host"
        Write-C ("[!] Не удалось загрузить логи: " + (Protect-ReportText $_.Exception.Message)) Red
        Write-C ("Локальные файлы сохранены: " + $reportPath + " ; " + $zipPath) Yellow
        Write-C "Отправьте ZIP вручную в @pesherkino_support." Yellow
        return $null
    }
}

function Show-ActionError {
    param([string]$Message,[string]$Advice = "Повторите действие. Диагностический архив автоматически подготовлен для поддержки.",[object]$ErrorRecord)
    if ($ErrorRecord) {
        Add-DiagnosticError -ErrorRecord $ErrorRecord -Context "Сбой операции PESHERKINO FIX"
        if ([string]::IsNullOrWhiteSpace($Message)) { $Message = [string]$ErrorRecord.Exception.Message }
    } else { Add-DiagnosticError -Message $Message -Context "Сбой операции PESHERKINO FIX" }
    Write-C ("[Ошибка] " + $Message) Red
    Write-C ("Что сделать: " + $Advice) Yellow
    if (-not $script:AutoUploadAttempted) {
        $script:AutoUploadAttempted = $true
        Send-DiagnosticReport -Reason $Message | Out-Null
    }
}

function Write-C {
    param([string]$Text, [ConsoleColor]$Color = [ConsoleColor]::Gray)
    $script:SessionEvents.Add(("{0:HH:mm:ss} | {1}" -f [DateTime]::Now,(Protect-ReportText $Text)))
    # Keep reports compact during long sessions.
    if ($script:SessionEvents.Count -gt 300) { $script:SessionEvents.RemoveAt(0) }
    if ($Color -eq [ConsoleColor]::Cyan) { Write-Accent $Text }
    else { Write-Host $Text -ForegroundColor $Color }
}

function Show-Header {
    Clear-Host
    Write-Host "PESHERKINO " -NoNewline -ForegroundColor White
    Write-Accent "FIX"
    Write-Host "Работаем ради вас" -ForegroundColor Gray
    $engineLabel = switch ($script:InstalledEngineState) {
        "Checking" { "Проверка..." }
        "NotInstalled" { "Не установлено" }
        "Partial" { "Не определено · требуется проверка" }
        default { if($script:Engine -eq "droute"){"Droute · SOCKS5"}else{"Drover · HTTP"} }
    }
    Write-Host ("Ядро Discord Fix: " + $engineLabel) -ForegroundColor DarkCyan
    Write-Host ("─" * (Get-TuiWidth)) -ForegroundColor DarkGray
    Write-Host ""
}

function Add-UniquePath {
    param(
        [System.Collections.Generic.List[string]]$List,
        [string]$Path
    )

    if ([string]::IsNullOrWhiteSpace($Path)) { return }

    try {
        $full = [IO.Path]::GetFullPath(
            [Environment]::ExpandEnvironmentVariables($Path.Trim().Trim('"'))
        ).TrimEnd('\')
    }
    catch { return }

    if (-not (Test-Path -LiteralPath $full -PathType Container)) { return }

    if (-not $List.Contains($full)) {
        $List.Add($full)
    }
}

function Add-RootFromExecutable {
    param(
        [System.Collections.Generic.List[string]]$Roots,
        [string]$ExecutablePath
    )

    if ([string]::IsNullOrWhiteSpace($ExecutablePath)) { return }

    $exe = [Environment]::ExpandEnvironmentVariables($ExecutablePath.Trim().Trim('"'))
    if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) { return }

    $dir = Split-Path -Parent $exe
    $name = [IO.Path]::GetFileName($exe)

    if ($name -ieq "Update.exe") {
        Add-UniquePath -List $Roots -Path $dir
        return
    }

    if ($name -in @("Discord.exe","DiscordCanary.exe","DiscordPTB.exe")) {
        $leaf = Split-Path -Leaf $dir
        if ($leaf -like "app-*") {
            Add-UniquePath -List $Roots -Path (Split-Path -Parent $dir)
        }
        else {
            Add-UniquePath -List $Roots -Path $dir
        }
    }
}

function Add-RootFromCommand {
    param(
        [System.Collections.Generic.List[string]]$Roots,
        [string]$Command
    )

    if ([string]::IsNullOrWhiteSpace($Command)) { return }

    $exe = $null

    if ($Command -match '^\s*"([^"]+\.exe)"') {
        $exe = $Matches[1]
    }
    elseif ($Command -match '^\s*([^\s]+\.exe)') {
        $exe = $Matches[1]
    }

    if ($exe) {
        Add-RootFromExecutable -Roots $Roots -ExecutablePath $exe
    }
}

function Get-DiscordBaseDirs {
    $roots = New-Object System.Collections.Generic.List[string]

    foreach ($p in @(
        (Join-Path $env:LOCALAPPDATA "Discord"),
        (Join-Path $env:LOCALAPPDATA "DiscordCanary"),
        (Join-Path $env:LOCALAPPDATA "DiscordPTB")
    )) {
        Add-UniquePath -List $roots -Path $p
    }

    foreach ($key in @(
        "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\Discord",
        "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\DiscordCanary",
        "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\DiscordPTB"
    )) {
        if (-not (Test-Path $key)) { continue }

        try {
            $item = Get-ItemProperty -Path $key -ErrorAction Stop

            if ($item.InstallLocation) {
                $loc = [Environment]::ExpandEnvironmentVariables([string]$item.InstallLocation)
                $leaf = Split-Path -Leaf ($loc.TrimEnd('\'))

                if ($leaf -like "app-*") {
                    Add-UniquePath -List $roots -Path (Split-Path -Parent $loc)
                }
                else {
                    Add-UniquePath -List $roots -Path $loc
                }
            }

            if ($item.UninstallString) {
                Add-RootFromCommand -Roots $roots -Command ([string]$item.UninstallString)
            }
        }
        catch {}
    }

    foreach ($key in @(
        "HKCU:\Software\Classes\Discord\shell\open\command",
        "HKCU:\Software\Classes\DiscordCanary\shell\open\command",
        "HKCU:\Software\Classes\DiscordPTB\shell\open\command"
    )) {
        if (-not (Test-Path $key)) { continue }

        try {
            $command = (Get-Item -Path $key -ErrorAction Stop).GetValue("")
            Add-RootFromCommand -Roots $roots -Command ([string]$command)
        }
        catch {}
    }

    try {
        Get-ChildItem -Path $env:LOCALAPPDATA -Directory -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -like "Discord*" } |
            ForEach-Object {
                if ((Test-Path (Join-Path $_.FullName "Update.exe")) -or
                    (Get-ChildItem -Path $_.FullName -Directory -Filter "app-*" -ErrorAction SilentlyContinue | Select-Object -First 1)) {
                    Add-UniquePath -List $roots -Path $_.FullName
                }
            }
    }
    catch {}

    return @($roots)
}

function Get-DiscordDirs {
    $dirs = New-Object System.Collections.Generic.List[string]
    $exeNames = @("Discord.exe","DiscordCanary.exe","DiscordPTB.exe")

    foreach ($root in @(Get-DiscordBaseDirs)) {
        foreach ($exe in $exeNames) {
            if (Test-Path -LiteralPath (Join-Path $root $exe) -PathType Leaf) {
                Add-UniquePath -List $dirs -Path $root
                break
            }
        }

        try {
            Get-ChildItem -Path $root -Directory -Filter "app-*" -ErrorAction SilentlyContinue |
                ForEach-Object {
                    $dir = $_.FullName
                    foreach ($exe in $exeNames) {
                        if (Test-Path -LiteralPath (Join-Path $dir $exe) -PathType Leaf) {
                            Add-UniquePath -List $dirs -Path $dir
                            break
                        }
                    }
                }
        }
        catch {}
    }

    return @($dirs)
}

function Test-OfficialDiscordDownloadUri {
    param([uri]$Uri)

    if (-not $Uri.IsAbsoluteUri -or $Uri.Scheme -ne "https" -or
        $Uri.Port -ne 443 -or $Uri.UserInfo) { return $false }

    foreach ($domain in @("discord.com", "discordapp.com", "discordapp.net")) {
        if ($Uri.DnsSafeHost -ieq $domain -or
            $Uri.DnsSafeHost.EndsWith("." + $domain, [StringComparison]::OrdinalIgnoreCase)) {
            return $true
        }
    }
    return $false
}

function New-DownloadProgressState {
    param([long]$ElapsedMs)
    $samples = New-Object 'System.Collections.Generic.List[object]'
    $samples.Add([pscustomobject]@{Bytes=0L; Ms=$ElapsedMs})
    return [pscustomobject]@{Samples=$samples; LastDrawMs=$ElapsedMs-1000}
}

function Update-DownloadProgress {
    param([object]$State, [long]$Bytes, [long]$ExpectedBytes, [long]$ElapsedMs)
    $State.Samples.Add([pscustomobject]@{Bytes=$Bytes; Ms=$ElapsedMs})
    # Use the recent five-second window rather than the average since startup.
    while ($State.Samples.Count -gt 2 -and $State.Samples[1].Ms -le ($ElapsedMs-5000)) { $State.Samples.RemoveAt(0) }
    $first = $State.Samples[0]
    $speed = [Math]::Max(0,($Bytes-$first.Bytes)) / [Math]::Max(0.1,($ElapsedMs-$first.Ms)/1000.0)
    $progress = @{ Activity="Скачивание Discord"; Status=("{0:N1} МБ · {1:N1} МБ/с" -f ($Bytes/1MB),($speed/1MB)) }
    if ($ExpectedBytes -gt 0) {
        $progress.Status = "{0:N1} / {1:N1} МБ · {2:N1} МБ/с" -f ($Bytes/1MB),($ExpectedBytes/1MB),($speed/1MB)
        $progress.PercentComplete = [int][Math]::Min(100,$Bytes*100.0/$ExpectedBytes)
        if ($speed -gt 0) { $progress.SecondsRemaining = [int][Math]::Min([int]::MaxValue,[Math]::Max(0,($ExpectedBytes-$Bytes)/$speed)) }
    }
    Write-Progress @progress
}

function ConvertTo-NativeArgument {
    param([AllowEmptyString()][string]$Value)
    # Quote for ProcessStartInfo.Arguments (Windows CRT); no cmd or PowerShell shell.
    return '"' + (($Value -replace '(\\*)"', '$1$1\"') -replace '(\\+)$', '$1$1') + '"'
}

function Receive-DiscordInstallerWithCurl {
    param([string]$CurlPath, [uri]$Uri, [string]$OutFile, [long]$ExpectedBytes,
        [Diagnostics.Stopwatch]$Watch, [switch]$UseProxy)
    if (-not (Test-OfficialDiscordDownloadUri $Uri)) { throw "Недопустимый адрес загрузки Discord." }
    $remaining = [int][Math]::Floor(1200-$Watch.Elapsed.TotalSeconds)
    if ($remaining -le 0) { throw "Превышено время загрузки Discord (20 минут)." }
    $proxy = if ($UseProxy) { $ProxyUri } else { '' }
    $arguments = @('--disable','--fail','--silent','--show-error','--proto','=https',
        '--connect-timeout','30','--max-time',[string]$remaining,'--max-filesize',[string](512MB),
        '--proxy',$proxy,'--noproxy','','--user-agent','Pesherkino-Discord-Installer',
        '--output',$OutFile,'--write-out','%{http_code}',$Uri.AbsoluteUri)
    # No --location: redirects were validated above, and a new redirect must fail.
    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = $CurlPath
    $info.Arguments = ($arguments | ForEach-Object { ConvertTo-NativeArgument $_ }) -join ' '
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $process = New-Object Diagnostics.Process
    $process.StartInfo = $info
    $state = New-DownloadProgressState $Watch.ElapsedMilliseconds
    try {
        if (-not $process.Start()) { throw "Не удалось запустить curl.exe." }
        $stdout = $process.StandardOutput.ReadToEndAsync()
        $stderr = $process.StandardError.ReadToEndAsync()
        while (-not $process.WaitForExit(250)) {
            $size = 0L
            if (Test-Path -LiteralPath $OutFile) { $size = (Get-Item -LiteralPath $OutFile).Length }
            if ($size -gt 512MB -or $Watch.Elapsed.TotalMinutes -ge 20) { throw "Превышен лимит размера или времени загрузки Discord." }
            if (($Watch.ElapsedMilliseconds-$state.LastDrawMs) -ge 1000) {
                Update-DownloadProgress $state $size $ExpectedBytes $Watch.ElapsedMilliseconds
                # Rendering may be slow in Windows PowerShell. Throttle after rendering.
                $state.LastDrawMs = $Watch.ElapsedMilliseconds
            }
        }
        $process.WaitForExit()
        $httpCode = $stdout.Result.Trim()
        $errorText = $stderr.Result.Trim()
        if ($process.ExitCode -ne 0) {
            if ($errorText.Length -gt 500) { $errorText = $errorText.Substring(0,500) }
            throw "curl.exe завершился с кодом $($process.ExitCode): $errorText"
        }
        if ($httpCode -ne '200') { throw "Сервер загрузки вернул HTTP $httpCode. Автоматические перенаправления curl отключены." }
        $size = (Get-Item -LiteralPath $OutFile -ErrorAction Stop).Length
        if ($size -eq 0 -or $size -gt 512MB -or ($ExpectedBytes -gt 0 -and $size -ne $ExpectedBytes)) {
            throw "Установщик Discord скачан не полностью или превышает допустимый размер."
        }
    }
    finally {
        try { if ($process.Id -and -not $process.HasExited) { $process.Kill(); $process.WaitForExit(5000) | Out-Null } } catch {}
        $process.Dispose()
    }
}

function Receive-DiscordInstaller {
    param([string]$OutFile, [switch]$UseProxy)

    # Validate every redirect; never follow an HTTP URL or a third-party mirror.
    $uri = [uri]$DiscordDownloadUrl
    $oldTls = [Net.ServicePointManager]::SecurityProtocol
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $curl = Get-Command curl.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    try {
        [Net.ServicePointManager]::SecurityProtocol = $oldTls -bor [Net.SecurityProtocolType]::Tls12
        for ($hop = 0; $hop -lt 10; $hop++) {
            if (-not (Test-OfficialDiscordDownloadUri -Uri $uri)) {
                throw "Загрузка перенаправлена на неофициальный или небезопасный адрес: $uri"
            }
            $request = [Net.HttpWebRequest]::Create($uri)
            $request.AllowAutoRedirect = $false
            $request.Timeout = 30000
            $request.ReadWriteTimeout = 30000
            $request.UserAgent = "Pesherkino-Discord-Installer"
            $request.Proxy = $null
            if ($UseProxy) { $request.Proxy = New-Object Net.WebProxy($ProxyUri) }
            $response = $null
            $inputStream = $null
            $outputStream = $null
            try {
                $response = $request.GetResponse()
                $code = [int]$response.StatusCode
                if ($code -in @(301,302,303,307,308)) {
                    $location = $response.Headers["Location"]
                    if (-not $location) { throw "Discord вернул перенаправление без адреса." }
                    $uri = New-Object Uri($uri, $location)
                    continue
                }
                if ($code -ne 200) { throw "Сервер загрузки Discord вернул HTTP $code." }
                if ($response.ContentLength -gt 512MB) { throw "Установщик Discord слишком большой." }

                if ($curl) {
                    $expectedBytes = $response.ContentLength
                    $response.Close()
                    $response = $null
                    Write-C "[*] Загрузка через curl.exe." Gray
                    Receive-DiscordInstallerWithCurl -CurlPath $curl.Source -Uri $uri -OutFile $OutFile -ExpectedBytes $expectedBytes -Watch $watch -UseProxy:$UseProxy
                    return
                }

                $inputStream = $response.GetResponseStream()
                $outputStream = [IO.File]::Create($OutFile)
                $buffer = New-Object byte[] 65536
                $total = 0L
                $state = New-DownloadProgressState $watch.ElapsedMilliseconds
                while (($read = $inputStream.Read($buffer,0,$buffer.Length)) -gt 0) {
                    $total += $read
                    if ($total -gt 512MB -or $watch.Elapsed.TotalMinutes -ge 20) {
                        throw "Превышен лимит размера или времени загрузки Discord."
                    }
                    $outputStream.Write($buffer,0,$read)
                    if (($watch.ElapsedMilliseconds - $state.LastDrawMs) -ge 1000) {
                        Update-DownloadProgress $state $total $response.ContentLength $watch.ElapsedMilliseconds
                        $state.LastDrawMs = $watch.ElapsedMilliseconds
                    }
                }
                if ($total -eq 0 -or ($response.ContentLength -gt 0 -and $total -ne $response.ContentLength)) {
                    throw "Установщик Discord скачан не полностью."
                }
                return
            }
            finally {
                if ($outputStream) { $outputStream.Dispose() }
                if ($inputStream) { $inputStream.Dispose() }
                if ($response) { $response.Close() }
            }
        }
        throw "Слишком много перенаправлений при загрузке Discord."
    }
    finally {
        [Net.ServicePointManager]::SecurityProtocol = $oldTls
        Write-Progress -Activity "Скачивание Discord" -Completed
    }
}

function Assert-DiscordInstallerSignature {
    param([string]$Path)

    $signature = Get-AuthenticodeSignature -LiteralPath $Path
    if ($signature.Status -ne "Valid" -or -not $signature.SignerCertificate) {
        throw ("Цифровая подпись DiscordSetup.exe не прошла проверку: " + $signature.Status)
    }
    $publisher = $signature.SignerCertificate.GetNameInfo([Security.Cryptography.X509Certificates.X509NameType]::SimpleName, $false)
    if ($publisher -notmatch '^Discord,? Inc\.?$') {
        throw "Установщик подписан неизвестным издателем: $publisher"
    }
    Write-C ("[OK] Действительная цифровая подпись: " + $publisher) Green
}

function Install-DiscordApplication {
    # Only install Stable; existing PTB/Canary installations are left in place.
    if (@(Get-DiscordDirs | Where-Object {
        Test-Path -LiteralPath (Join-Path $_ "Discord.exe") -PathType Leaf
    }).Count -gt 0) {
        Write-C "[OK] Discord Stable уже установлен. Настраиваю подключение." Green
        return $true
    }
    if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT -or
        -not [Environment]::Is64BitOperatingSystem) {
        Show-ActionError "Установка Discord поддерживается на 64-битной Windows." "Запустите скрипт на компьютере с 64-битной Windows."
        return $false
    }

    $work = Join-Path ([IO.Path]::GetTempPath()) ("pesherkino-discord-" + [Guid]::NewGuid().ToString("N"))
    $setupProcess = $null
    $keepWork = $false
    New-Item -ItemType Directory -Path $work -Force | Out-Null
    try {
        $setup = Join-Path $work "DiscordSetup.exe"
        Write-InstallStage 1 7 "Скачивание Discord"
        $proxyCheck = Get-ProxySnapshot -Refresh
        if ($proxyCheck.SelectedHost) {
            Write-C ("[*] Выбран прокси " + $proxyCheck.SelectedHost + ":" + $ProxyPort + " (" + $proxyCheck.SelectedLatencyMs + " мс).") Cyan
        }
        else { Write-C "[!] Оба прокси недоступны для Discord. Попробую прямую загрузку официального установщика." Yellow }
        Write-C "[*] Скачиваю оригинальный Discord Stable через Pesherkino proxy..." Cyan
        if($script:Engine -eq "droute") {
            Write-C "[*] SOCKS5 используется ядром Droute после установки Discord; установщик загружаю напрямую." Cyan
            Receive-DiscordInstaller -OutFile $setup
        } else {
            try {
                Receive-DiscordInstaller -OutFile $setup -UseProxy
            }
            catch {
                Write-C ("[!] Загрузка через proxy не удалась: " + $_.Exception.Message) Yellow
                Write-C "[*] Пробую прямое подключение к официальным серверам Discord..." Cyan
                Remove-Item -LiteralPath $setup -Force -ErrorAction SilentlyContinue
                Receive-DiscordInstaller -OutFile $setup
            }
        }
        Write-InstallStage 2 7 "Проверка цифровой подписи"
        Assert-DiscordInstallerSignature -Path $setup
        Stop-Discord
        Write-InstallStage 3 7 "Установка приложения"
        Write-C "Дождитесь завершения официального установщика Discord." Gray
        $setupProcess = Start-Process -FilePath $setup -PassThru
        $watch = [Diagnostics.Stopwatch]::StartNew()
        while (-not $setupProcess.WaitForExit(1000)) {
            if ($watch.Elapsed.TotalMinutes -ge 5) {
                $keepWork = $true
                throw "Установщик ещё работает. Завершите установку в его окне, затем выберите основное действие в меню."
            }
        }
        if ($setupProcess.ExitCode -ne 0) {
            throw ("Установщик Discord завершился с кодом " + $setupProcess.ExitCode + ". Лог: %LOCALAPPDATA%\SquirrelTemp\SquirrelSetup.log")
        }
        # Some installers delegate extraction to a child process.
        $deadline = [DateTime]::UtcNow.AddSeconds(60)
        do {
            $stableDirs = @(Get-DiscordDirs | Where-Object {
                Test-Path -LiteralPath (Join-Path $_ "Discord.exe") -PathType Leaf
            })
            if ($stableDirs.Count -gt 0) { break }
            Start-Sleep -Seconds 1
        } while ([DateTime]::UtcNow -lt $deadline)
        if ($stableDirs.Count -eq 0) { throw "Установщик завершился, но Discord.exe не найден. Проверьте окно и лог установки." }

        Stop-Discord
        Write-C "[OK] Discord Stable установлен. Далее устанавливаю Drover." Green
        return $true
    }
    catch {
        Show-ActionError -ErrorRecord $_ "Проверьте окно установщика и соединение. Для загрузки прокси должен разрешать discord.com и *.discordapp.net. Сохраните отчёт при повторной ошибке."
        return $false
    }
    finally {
        if ($setupProcess -and -not $setupProcess.HasExited) { $keepWork = $true }
        if (-not $keepWork) { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

function Start-DiscordForLogin {
    $network = Get-ProxySnapshot -Refresh
    if (-not $network.SelectedHost) { throw "Оба прокси недоступны. Discord не запущен." }

    $candidates = @()
    foreach ($dir in @(Get-ActiveDiscordDirs)) {
        if ((Get-DroverState -Dir $dir) -ne "Pesherkino") { continue }

        if($script:Engine -eq "drover") {
            # Drover configuration is generated only for the Drover engine.
            $iniPath = Join-Path $dir "drover.ini"
            $ini = "[drover]" + [Environment]::NewLine + "proxy = " + $ProxyUri + [Environment]::NewLine
            [IO.File]::WriteAllText($iniPath,$ini,[Text.Encoding]::ASCII)
        }

        foreach ($exe in @("Discord.exe","DiscordPTB.exe","DiscordCanary.exe")) {
            $path = Join-Path $dir $exe
            if (Test-Path -LiteralPath $path -PathType Leaf) {
                $candidates += [pscustomobject]@{ Directory = $dir; Path = $path; Stable = ($exe -eq "Discord.exe") }
                break
            }
        }
    }
    $target = $candidates | Sort-Object Stable -Descending | Select-Object -First 1
    if (-not $target) { throw "Актуальная версия Discord с настроенным подключением не найдена. Выберите «Восстановить подключение»." }

    Start-Process -FilePath $target.Path -WorkingDirectory $target.Directory | Out-Null
    $activePort = if($script:Engine -eq "droute"){$DrouteProxyPort}else{$ProxyPort}
    Write-C ("[OK] Discord запущен через " + $ProxyHost + ":" + $activePort + ".") Green
    Write-C "Войдите в окне Discord: почта/пароль и 2FA либо QR-код с телефона." White
}
function Install-DiscordAndDrover {
    Show-Header
    if (Install-DiscordApplication) {
        if (Deploy-Drover -Mode Install -ContinueInstallation) {
            try { Start-DiscordForLogin }
            catch { Show-ActionError -ErrorRecord $_ "Запустите Discord вручную или выберите «Восстановить подключение»." }
        }
    }
}

function Get-DroverState {
    param([string]$Dir)

    if($script:Engine -eq "droute") { return (Get-DrouteState -Dir $Dir) }

    $dll = Join-Path $Dir "version.dll"
    $ini = Join-Path $Dir "drover.ini"
    $packet = Join-Path $Dir "drover-packet.bin"

    $hasDll = Test-Path -LiteralPath $dll -PathType Leaf
    $hasIni = Test-Path -LiteralPath $ini -PathType Leaf
    $hasPacket = Test-Path -LiteralPath $packet -PathType Leaf

    if (-not $hasDll -and -not $hasIni -and -not $hasPacket) {
        return "NotInstalled"
    }

    if ($hasIni) {
        try {
            $text = Get-Content -LiteralPath $ini -Raw -ErrorAction Stop
            foreach ($knownProxy in (@($ProxyServers) + @($ProxyFallbackIps))) {
                if ($text -match [regex]::Escape($knownProxy)) {
                    if ($hasDll) { return "Pesherkino" }
                    return "PesherkinoPartial"
                }
            }
        }
        catch {}
    }

    if ($hasDll -and $hasIni) { return "OtherDrover" }
    return "Partial"
}

function Stop-Discord {
    $found = $false

    foreach ($name in @("Discord","DiscordCanary","DiscordPTB")) {
        $procs = @(Get-Process -Name $name -ErrorAction SilentlyContinue)
        if ($procs.Count -gt 0) {
            $found = $true
            $procs | Stop-Process -Force -ErrorAction SilentlyContinue
        }
    }

    if ($found) {
        Write-C "[*] Запущенный Discord закрыт." Cyan
        Start-Sleep -Milliseconds 1000
    }
}

function Test-ProxyConnect {
    param(
        [Parameter(Mandatory=$true)][string]$TargetHost,
        [int]$TargetPort = 443,
        [string]$ProxyServer
    )

    $client = $null
    $reader = $null

    try {
        $client = New-Object System.Net.Sockets.TcpClient
        if ([string]::IsNullOrWhiteSpace($ProxyServer)) { $ProxyServer = $script:ProxyHost }
        $async = $client.BeginConnect($ProxyServer,$ProxyPort,$null,$null)

        if (-not $async.AsyncWaitHandle.WaitOne(5000,$false)) {
            $client.Close()
            return [pscustomobject]@{
                Success = $false
                StatusCode = 0
                StatusLine = "Proxy TCP timeout"
            }
        }

        $client.EndConnect($async)

        $stream = $client.GetStream()
        $stream.ReadTimeout = 7000
        $stream.WriteTimeout = 7000

        $nl = [Environment]::NewLine
        $request =
            "CONNECT " + $TargetHost + ":" + $TargetPort + " HTTP/1.1" + $nl +
            "Host: " + $TargetHost + ":" + $TargetPort + $nl +
            "Proxy-Connection: close" + $nl + $nl

        $bytes = [Text.Encoding]::ASCII.GetBytes($request)
        $stream.Write($bytes,0,$bytes.Length)
        $stream.Flush()

        $reader = New-Object IO.StreamReader($stream,[Text.Encoding]::ASCII,$false,1024,$true)
        $line = $reader.ReadLine()

        $code = 0
        if ($line -match '^HTTP/\d(?:\.\d)?\s+(\d{3})') {
            $code = [int]$Matches[1]
        }

        return [pscustomobject]@{
            Success = ($code -eq 200)
            StatusCode = $code
            StatusLine = [string]$line
        }
    }
    catch {
        return [pscustomobject]@{
            Success = $false
            StatusCode = 0
            StatusLine = $_.Exception.Message
        }
    }
    finally {
        if ($reader) { try { $reader.Dispose() } catch {} }
        if ($client) { try { $client.Close() } catch {} }
    }
}

function Test-ProxyDiscordApi {
    param([Parameter(Mandatory=$true)][string]$ProxyServer)
    $oldTls = [Net.ServicePointManager]::SecurityProtocol
    $response = $null
    $reader = $null
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $statusCode = 0
    try {
        [Net.ServicePointManager]::SecurityProtocol = $oldTls -bor [Net.SecurityProtocolType]::Tls12
        $request = [Net.HttpWebRequest]::Create("https://discord.com/api/v10/gateway")
        $proxyAddress = "http://" + $ProxyServer + ":" + $ProxyPort
        $request.Proxy = New-Object Net.WebProxy($proxyAddress)
        $request.Method = "GET"
        $request.UserAgent = "Pesherkino-Discord-Installer"
        $request.Timeout = 10000
        $request.ReadWriteTimeout = 10000
        $request.AllowAutoRedirect = $false
        $response = $request.GetResponse()
        $statusCode = [int]$response.StatusCode
        $reader = New-Object IO.StreamReader($response.GetResponseStream())
        $payload = $reader.ReadToEnd() | ConvertFrom-Json
        $success = ($statusCode -eq 200 -and [string]$payload.url -match '^wss://gateway\.discord\.gg')
        return [pscustomobject]@{
            Success = $success
            StatusCode = $statusCode
            StatusLine = $(if ($success) { "Discord API HTTP 200" } else { "Unexpected Discord API response" })
            ElapsedMs = [int]$watch.ElapsedMilliseconds
        }
    }
    catch {
        try { $statusCode = [int]$_.Exception.Response.StatusCode } catch {}
        return [pscustomobject]@{
            Success = $false
            StatusCode = $statusCode
            StatusLine = (Protect-ReportText $_.Exception.Message)
            ElapsedMs = [int]$watch.ElapsedMilliseconds
        }
    }
    finally {
        if ($reader) { try { $reader.Dispose() } catch {} }
        if ($response) { try { $response.Close() } catch {} }
        [Net.ServicePointManager]::SecurityProtocol = $oldTls
        $watch.Stop()
    }
}

function Test-PesherkinoProxy {
    param([switch]$Quiet)

    $network = Get-ProxySnapshot -Refresh
    $discord = $network.Discord

    if (-not $discord.Success) {
        if (-not $Quiet) {
            Write-C ("[ERROR] CONNECT discord.com:443 не прошёл: " + $discord.StatusLine) Red
            if ($discord.StatusCode -eq 407) {
                Write-C "[ERROR] Сервер требует Proxy Authentication, а публичный установщик не содержит credentials." Red
            }
        }
        return $false
    }

    $blocked = $network.Blocked

    if ($blocked.StatusCode -ne 403) {
        if (-not $Quiet) {
            if ($blocked.Success) { Show-ActionError "Прокси разрешает example.com." "Проверьте FilterDefaultDeny Yes и список разрешённых доменов Tinyproxy." }
            else { Show-ActionError ("Запрет посторонних сайтов не подтверждён: " + $blocked.StatusLine) "Повторите проверку соединения. Для подтверждения запрета ожидается HTTP 403 от прокси." }
        }
        return $false
    }

    if (-not $Quiet) {
        Write-C "[OK] CONNECT discord.com:443 проходит." Green
        Write-C ("[OK] Посторонний example.com заблокирован (" + $blocked.StatusCode + ").") Green
    }

    return $true
}

function Download-Drover {
    param([Parameter(Mandatory=$true)][string]$WorkDir)

    $headers = @{
        "User-Agent" = "Pesherkino-Discord-Installer"
        "Accept" = "application/vnd.github+json"
    }

    Write-C "[*] Получаю последний релиз Discord Drover..." Cyan
    $release = Invoke-RestMethod -Uri $ReleaseApi -Headers $headers

    $asset = $release.assets |
        Where-Object { $_.name -like "*.zip" } |
        Select-Object -First 1

    if (-not $asset) { throw "В latest release Discord Drover не найден ZIP-файл." }

    Write-C ("[*] Discord Drover: " + $release.tag_name) Cyan

    $zip = Join-Path $WorkDir $asset.name
    Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $zip -Headers $headers -UseBasicParsing

    if ($asset.digest -and ([string]$asset.digest).StartsWith("sha256:")) {
        $expected = ([string]$asset.digest).Substring(7).ToLowerInvariant()
        $actual = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant()

        if ($actual -ne $expected) { throw "SHA256 скачанного Discord Drover не совпадает." }
        Write-C "[OK] SHA256 релиза проверен." Green
    }

    $extractDir = Join-Path $WorkDir "drover"
    Expand-Archive -Path $zip -DestinationPath $extractDir -Force

    $dll = Get-ChildItem -Path $extractDir -Recurse -File -Filter "version.dll" |
        Select-Object -First 1

    if (-not $dll) { throw "В архиве Discord Drover не найден version.dll." }

    $packet = Get-ChildItem -Path $extractDir -Recurse -File -Filter "drover-packet.bin" |
        Select-Object -First 1

    return @{
        Version = $release.tag_name
        Dll = $dll.FullName
        Packet = $(if ($packet) { $packet.FullName } else { $null })
    }
}

function Save-LocalCopy {
    try {
        New-Item -ItemType Directory -Path $LocalDir -Force | Out-Null
        if ($PSCommandPath -and (Test-Path $PSCommandPath)) {
            Copy-Item -Path $PSCommandPath -Destination (Join-Path $LocalDir "Pesherkino-Discord.ps1") -Force
        }
    }
    catch {}
}


function Save-DiscordEngine {
    param([ValidateSet("drover","droute")][string]$Engine)
    New-Item -ItemType Directory -Path $EngineConfigDir -Force | Out-Null
    $payload = [pscustomobject]@{ engine = $Engine; updatedAt = [DateTimeOffset]::Now.ToString("o") } | ConvertTo-Json
    [IO.File]::WriteAllText($EngineConfigFile,$payload,[Text.Encoding]::UTF8)
    $script:Engine = $Engine
    $script:ProxySnapshot = $null
    $script:DrouteProxySnapshot = $null
}

function Test-Socks5Connect {
    param(
        [Parameter(Mandatory=$true)][string]$ProxyServer,
        [Parameter(Mandatory=$true)][string]$TargetHost,
        [int]$TargetPort = 443
    )
    $client = $null
    $tlsStream = $null
    try {
        $client = New-Object System.Net.Sockets.TcpClient
        $async = $client.BeginConnect($ProxyServer,$DrouteProxyPort,$null,$null)
        if (-not $async.AsyncWaitHandle.WaitOne(5000,$false)) {
            return [pscustomobject]@{ Success=$false; ReplyCode=-1; StatusCode=0; StatusLine="SOCKS5 TCP timeout" }
        }
        $client.EndConnect($async)
        $stream = $client.GetStream()
        $stream.ReadTimeout = 5000
        $stream.WriteTimeout = 5000

        # SOCKS5 greeting: version 5, one method, no authentication.
        [byte[]]$hello = @(5,1,0)
        $stream.Write($hello,0,$hello.Length)
        $version = $stream.ReadByte()
        $method = $stream.ReadByte()
        if ($version -ne 5 -or $method -ne 0) {
            return [pscustomobject]@{ Success=$false; ReplyCode=-1; StatusCode=0; StatusLine=("SOCKS5 auth negotiation failed (v={0}, method={1})" -f $version,$method) }
        }

        # Weave resolves destinations on the client and sends IPv4 addresses to SOCKS5.
        # Probe the same wire format so domain ACLs are tested against the actual Droute path.
        $resolved = [Net.Dns]::GetHostAddresses($TargetHost) |
            Where-Object { $_.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetwork } |
            Select-Object -First 1
        if(-not $resolved){throw "No IPv4 address resolved for $TargetHost."}
        $ipBytes = $resolved.GetAddressBytes()
        $portBytes = [BitConverter]::GetBytes([Net.IPAddress]::HostToNetworkOrder([int16]$TargetPort))
        [byte[]]$request = @([byte]5,[byte]1,[byte]0,[byte]1) + $ipBytes + @($portBytes[0],$portBytes[1])
        $stream.Write($request,0,$request.Length)

        $ver = $stream.ReadByte()
        $reply = $stream.ReadByte()
        $reserved = $stream.ReadByte()
        $addressType = $stream.ReadByte()
        if ($ver -lt 0 -or $reply -lt 0 -or $addressType -lt 0) { throw "SOCKS5 server closed the connection during CONNECT." }
        switch ($addressType) {
            1 { for($i=0;$i -lt 4;$i++){ if($stream.ReadByte() -lt 0){throw "Incomplete SOCKS5 IPv4 response."} } }
            3 { $length=$stream.ReadByte(); for($i=0;$i -lt $length;$i++){ if($stream.ReadByte() -lt 0){throw "Incomplete SOCKS5 domain response."} } }
            4 { for($i=0;$i -lt 16;$i++){ if($stream.ReadByte() -lt 0){throw "Incomplete SOCKS5 IPv6 response."} } }
            default { throw "Unknown SOCKS5 address type: $addressType" }
        }
        $null = $stream.ReadByte(); $null = $stream.ReadByte()

        if($ver -ne 5 -or $reply -ne 0) {
            return [pscustomobject]@{
                Success=$false; ReplyCode=[int]$reply; StatusCode=[int]$reply
                TlsSuccess=$false; StatusLine=("SOCKS5 CONNECT reply={0}" -f $reply)
            }
        }

        # Complete TLS using the requested hostname as SNI. This is required
        # for servers that enforce the Discord allowlist at the TLS layer.
        $tlsStream = New-Object System.Net.Security.SslStream($stream,$false)
        $tlsStream.AuthenticateAsClient($TargetHost)
        return [pscustomobject]@{
            Success=$true; ReplyCode=0; StatusCode=200; TlsSuccess=$true
            StatusLine=("SOCKS5 CONNECT + TLS SNI OK: {0}" -f $TargetHost)
        }
    }
    catch {
        return [pscustomobject]@{
            Success=$false; ReplyCode=$(if($null -ne $reply){[int]$reply}else{-1})
            StatusCode=0; TlsSuccess=$false
            StatusLine=(Protect-ReportText $_.Exception.Message)
        }
    }
    finally {
        if($tlsStream){try{$tlsStream.Dispose()}catch{}}
        if($client){try{$client.Close()}catch{}}
    }
}

function Test-Socks5UdpAssociate {
    param([Parameter(Mandatory=$true)][string]$ProxyServer)
    $client = $null
    try {
        $client = New-Object System.Net.Sockets.TcpClient
        $async = $client.BeginConnect($ProxyServer,$DrouteProxyPort,$null,$null)
        if (-not $async.AsyncWaitHandle.WaitOne(5000,$false)) { return $false }
        $client.EndConnect($async)
        $stream = $client.GetStream()
        $stream.ReadTimeout = 5000
        $stream.WriteTimeout = 5000
        [byte[]]$hello = @(5,1,0)
        $stream.Write($hello,0,$hello.Length)
        if ($stream.ReadByte() -ne 5 -or $stream.ReadByte() -ne 0) { return $false }
        # UDP ASSOCIATE, wildcard client endpoint.
        [byte[]]$request = @(5,3,0,1,0,0,0,0,0,0)
        $stream.Write($request,0,$request.Length)
        $ver=$stream.ReadByte(); $reply=$stream.ReadByte(); $null=$stream.ReadByte(); $atype=$stream.ReadByte()
        if ($ver -ne 5 -or $reply -ne 0) { return $false }
        switch($atype) {
            1 { for($i=0;$i -lt 4;$i++){if($stream.ReadByte() -lt 0){return $false}} }
            3 { $n=$stream.ReadByte(); for($i=0;$i -lt $n;$i++){if($stream.ReadByte() -lt 0){return $false}} }
            4 { for($i=0;$i -lt 16;$i++){if($stream.ReadByte() -lt 0){return $false}} }
            default { return $false }
        }
        $null=$stream.ReadByte(); $null=$stream.ReadByte()
        return $true
    } catch { return $false }
    finally { if($client){try{$client.Close()}catch{}} }
}

function Get-DrouteProxySnapshot {
    param([switch]$Refresh)
    if (-not $Refresh -and $script:DrouteProxySnapshot -and
        ([DateTime]::UtcNow - $script:DrouteProxySnapshot.CheckedAt).TotalSeconds -lt 30) {
        return $script:DrouteProxySnapshot
    }
    $candidates = @()
    foreach($hostName in $DrouteProxyServers) {
        $watch = [Diagnostics.Stopwatch]::StartNew()
        $discord = Test-Socks5Connect -ProxyServer $hostName -TargetHost "discord.com" -TargetPort 443
        $blocked = Test-Socks5Connect -ProxyServer $hostName -TargetHost "example.com" -TargetPort 443
        $udp = Test-Socks5UdpAssociate -ProxyServer $hostName
        $watch.Stop()
        $blockedByAcl = ($blocked.ReplyCode -eq 2) -or ($blocked.ReplyCode -eq 0 -and -not $blocked.TlsSuccess)
        $valid = $discord.Success -and $blockedByAcl -and $udp
        $detail = if(-not $discord.Success) { $discord.StatusLine }
            elseif(-not $blockedByAcl) { "Whitelist check failed: example.com passed SOCKS5/TLS" }
            elseif(-not $udp) { "SOCKS5 UDP ASSOCIATE is unavailable (voice / screen share may fail)" }
            else { "Discord TCP + TLS SNI allowed; example.com denied; UDP ASSOCIATE negotiated (relay traffic not yet verified)" }
        $candidates += [pscustomobject]@{
            Host=$hostName; Uri=("socks5://{0}:{1}" -f $hostName,$DrouteProxyPort)
            Success=[bool]$valid; LatencyMs=[int]$watch.ElapsedMilliseconds
            Discord=$discord
            Blocked=[pscustomobject]@{
                Success=[bool]$blockedByAcl
                StatusCode=$(if($blockedByAcl){403}else{$blocked.ReplyCode})
                StatusLine=$blocked.StatusLine
            }
            UdpAvailable=[bool]$udp; Detail=$detail
        }
    }
    $selected = $null
    if($script:ManualDrouteProxyHost) {
        $selected = $candidates | Where-Object { $_.Success -and $_.Host -eq $script:ManualDrouteProxyHost } | Select-Object -First 1
    }
    if(-not $selected) {
        $script:ManualDrouteProxyHost = $null
        $selected = $candidates | Where-Object { $_.Success } | Sort-Object LatencyMs | Select-Object -First 1
    }
    $script:DrouteProxyCandidates = $candidates
    if($selected) {
        $script:ProxyHost=$selected.Host; $script:ProxyUri=$selected.Uri
        $state="SOCKS5 · $($selected.Host):$DrouteProxyPort · $($selected.LatencyMs) мс"
        $color=[ConsoleColor]::Green
    } else {
        $script:ProxyHost=if($DrouteProxyServers.Count -gt 0){$DrouteProxyServers[0]}else{"не задан"}
        $script:ProxyUri="socks5://$($script:ProxyHost):$DrouteProxyPort"
        $state="Нет подходящего SOCKS5 endpoint"
        $color=[ConsoleColor]::Red
    }
    $first=$candidates | Select-Object -First 1
    $script:ProxySnapshot=[pscustomobject]@{
        CheckedAt=[DateTime]::UtcNow; Candidates=$candidates
        SelectedHost=$(if($selected){$selected.Host}else{$null})
        SelectedLatencyMs=$(if($selected){$selected.LatencyMs}else{0})
        Discord=$(if($selected){$selected.Discord}elseif($first){$first.Discord}else{@{Success=$false;StatusCode=0;StatusLine="No SOCKS5 endpoint configured"}})
        Blocked=$(if($selected){$selected.Blocked}elseif($first){$first.Blocked}else{@{Success=$false;StatusCode=0;StatusLine="No SOCKS5 endpoint configured"}})
        UdpAvailable=[bool]($selected -and $selected.UdpAvailable)
        State=$state; Color=$color
    }
    $script:DrouteProxySnapshot=$script:ProxySnapshot
    $script:ProxyCandidates=$candidates
    return $script:ProxySnapshot
}

function Get-DrouteState {
    param([string]$Dir)
    $required=@("version.dll","droute.dll","weave_proxy.dll")
    $present=0
    foreach($name in $required){if(Test-Path -LiteralPath (Join-Path $Dir $name) -PathType Leaf){$present++}}
    if($present -eq $required.Count){return "Pesherkino"}
    if($present -gt 0){return "Partial"}
    return "NotInstalled"
}

function Remove-DroverConfigOnly {
    param([string[]]$Dirs)
    foreach($dir in $Dirs) {
        foreach($name in @("drover.ini","drover-packet.bin")) {
            Remove-Item -LiteralPath (Join-Path $dir $name) -Force -ErrorAction SilentlyContinue
        }
    }
}

function Remove-DroverArtifactsAfterDroute {
    param([string[]]$Dirs)
    foreach($dir in $Dirs) {
        $state=Get-DrouteState -Dir $dir
        $iniPath=Join-Path $dir "drover.ini"
        if($state -eq "Pesherkino") {
            Remove-Item -LiteralPath $iniPath -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath (Join-Path $dir "drover-packet.bin") -Force -ErrorAction SilentlyContinue
            continue
        }
        if(Test-Path -LiteralPath $iniPath -PathType Leaf) {
            $owned=$false
            try {
                $ini=Get-Content -LiteralPath $iniPath -Raw
                foreach($hostName in @($ProxyServers)+@($ProxyFallbackIps)) {
                    if($ini -match [regex]::Escape($hostName)){$owned=$true;break}
                }
            } catch {}
            if($owned) {
                foreach($name in @("drover.ini","version.dll","drover-packet.bin")) {
                    Remove-Item -LiteralPath (Join-Path $dir $name) -Force -ErrorAction SilentlyContinue
                }
            }
        }
    }
}



function Remove-DroverArtifacts {
    param([string[]]$Dirs)
    foreach($dir in $Dirs) {
        $iniPath=Join-Path $dir "drover.ini"
        $packetPath=Join-Path $dir "drover-packet.bin"

        # drover-packet.bin is a Drover-specific companion marker. It lets
        # cleanup recover from a partially removed install where drover.ini
        # is already missing. A lone version.dll is deliberately not enough:
        # other Discord mods can use that filename too.
        $owned=Test-Path -LiteralPath $packetPath -PathType Leaf
        if(-not $owned -and (Test-Path -LiteralPath $iniPath -PathType Leaf)) {
            try {
                $ini=Get-Content -LiteralPath $iniPath -Raw -ErrorAction Stop
                foreach($hostName in @($ProxyServers)+@($ProxyFallbackIps)) {
                    if($ini -match [regex]::Escape($hostName)){ $owned=$true; break }
                }
            } catch {}
        }
        if(-not $owned){continue}

        foreach($name in @("drover.ini","version.dll","drover-packet.bin")) {
            $file=Join-Path $dir $name
            if(Test-Path -LiteralPath $file -PathType Leaf) {
                Remove-Item -LiteralPath $file -Force -ErrorAction Stop
            }
        }
        Write-C ("[OK] Компоненты Drover удалены: {0}" -f $dir) Green
    }
}

function Remove-DrouteInstallation {
    param([string[]]$Roots)

    # droute.dll / weave_proxy.dll однозначно указывают на Droute.
    # Один version.dll неоднозначен: его использует и Drover, поэтому
    # не считаем его доказательством Droute и не удаляем вслепую.
    $discordDirs=@(Get-DiscordDirs)
    $drouteDirs=@(
        foreach($dir in $discordDirs) {
            $drouteDll=Test-Path -LiteralPath (Join-Path $dir "droute.dll") -PathType Leaf
            $weaveDll=Test-Path -LiteralPath (Join-Path $dir "weave_proxy.dll") -PathType Leaf
            if($drouteDll -or $weaveDll){$dir}
        }
    )

    if($drouteDirs.Count -eq 0) {
        # Droute не установлен либо остался только неоднозначный version.dll.
        # При установке Drover он будет заменён штатным файлом Drover.
        return $true
    }

    $installer=Join-Path $DrouteLocalDir "droute.exe"
    $installerAvailable=Test-Path -LiteralPath $installer -PathType Leaf

    if($installerAvailable) {
        foreach($root in @($Roots)) {
            if([string]::IsNullOrWhiteSpace([string]$root)){continue}
            $rootPath=[IO.Path]::GetFullPath([string]$root).TrimEnd('\') + '\'
            $hasDrouteInRoot=$false
            foreach($dir in $drouteDirs) {
                $dirPath=[IO.Path]::GetFullPath([string]$dir)
                if($dirPath.Equals($rootPath.TrimEnd('\'),[StringComparison]::OrdinalIgnoreCase) -or
                   $dirPath.StartsWith($rootPath,[StringComparison]::OrdinalIgnoreCase)) {
                    $hasDrouteInRoot=$true
                    break
                }
            }
            # Не вызываем uninstall для Discord-каталогов, где Droute нет:
            # некоторые версии установщика считают это ошибкой.
            if(-not $hasDrouteInRoot){continue}

            try {
                $nativeArgs=@('--uninstall','--path',[string]$root)
                $argumentLine=($nativeArgs | ForEach-Object { ConvertTo-NativeArgument -Value ([string]$_) }) -join ' '
                $process=Start-Process -FilePath $installer -ArgumentList $argumentLine -Wait -PassThru -NoNewWindow -ErrorAction Stop
                if($null -eq $process) {
                    Write-C ("[!] Не удалось получить результат штатного удаления Droute из {0}. Перехожу к очистке подтверждённых файлов." -f $root) Yellow
                }
                elseif([int]$process.ExitCode -ne 0) {
                    Write-C ("[!] Штатное удаление Droute из {0} завершилось с кодом {1}. Проверяю и очищаю остатки." -f $root,[int]$process.ExitCode) Yellow
                }
            } catch {
                Write-C ("[!] Штатное удаление Droute из {0} не выполнено: {1}. Перехожу к очистке подтверждённых файлов." -f $root,$_.Exception.Message) Yellow
            }
        }
    }
    else {
        Write-C "[!] Локальный droute.exe отсутствует. Выполняю безопасную очистку подтверждённых файлов Droute." Yellow
    }

    # Recovery для прерванной/повреждённой установки: удаляем только каталоги,
    # в которых до очистки были найдены droute.dll или weave_proxy.dll.
    # version.dll удаляется только вместе с таким подтверждённым набором.
    foreach($dir in $drouteDirs) {
        foreach($name in @("version.dll","droute.dll","weave_proxy.dll")) {
            $file=Join-Path $dir $name
            if(Test-Path -LiteralPath $file -PathType Leaf) {
                Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue
            }
        }
    }

    # Не продолжаем установку другого ядра, если Droute-компоненты остались.
    $remaining=@(
        foreach($dir in @(Get-DiscordDirs)) {
            foreach($name in @("droute.dll","weave_proxy.dll")) {
                $file=Join-Path $dir $name
                if(Test-Path -LiteralPath $file -PathType Leaf){$file}
            }
        }
    )
    if($remaining.Count -gt 0) {
        throw ("Не удалось полностью очистить остатки Droute: " + ($remaining -join ", "))
    }

    Write-C ("[OK] Остатки Droute очищены в каталогах: {0}" -f $drouteDirs.Count) Green
    return $true
}

function Deploy-Droute {
    param(
        [ValidateSet("Install","Repair")][string]$Mode,
        [switch]$ContinueInstallation
    )
    if(-not $ContinueInstallation){Show-Header}
    if([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT -or -not [Environment]::Is64BitOperatingSystem) {
        throw "Droute поддерживается только на 64-битной Windows."
    }
    $dirs=@(Get-DiscordDirs)
    if($dirs.Count -eq 0) {
        Write-C "[*] Discord не найден. Сначала устанавливаю приложение." Cyan
        if(-not (Install-DiscordApplication)){return $false}
        $dirs=@(Get-DiscordDirs)
    }
    if($dirs.Count -eq 0){throw "Не удалось найти папку Discord после установки."}

    $null = Invoke-NetherusDnsRepair
    Write-InstallStage 1 5 "Проверка SOCKS5 endpoint"
    $network=Get-DrouteProxySnapshot -Refresh
    if(-not $network.SelectedHost) {
        foreach($candidate in $script:DrouteProxyCandidates){Write-C ("[!] {0}: {1}" -f $candidate.Host,$candidate.Detail) Yellow}
        throw "Нет доступного SOCKS5 endpoint на порту 4444."
    }
    Write-C ("[OK] SOCKS5 выбран: {0}:{1} ({2} мс)" -f $network.SelectedHost,$DrouteProxyPort,$network.SelectedLatencyMs) Green

    $work=Join-Path ([IO.Path]::GetTempPath()) ("pesherkino-droute-"+[Guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Path $work -Force | Out-Null
    try {
        Write-InstallStage 2 5 "Загрузка Droute"
        $headers=@{"User-Agent"="Pesherkino-Discord-Installer";"Accept"="application/vnd.github+json"}
        $release=Invoke-RestMethod -Uri $DrouteReleaseApi -Headers $headers
        $asset=$release.assets | Where-Object {$_.name -eq "droute.zip"} | Select-Object -First 1
        if(-not $asset){throw "В последнем релизе Droute не найден droute.zip."}
        $zip=Join-Path $work "droute.zip"
        Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $zip -Headers $headers -UseBasicParsing
        if($asset.digest -and ([string]$asset.digest).StartsWith("sha256:")) {
            $expected=([string]$asset.digest).Substring(7).ToLowerInvariant()
            $actual=(Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant()
            if($actual -ne $expected){throw "SHA256 архива Droute не совпадает с GitHub Release."}
        }
        $extract=Join-Path $work "extract"
        Expand-Archive -LiteralPath $zip -DestinationPath $extract -Force
        $installer=Get-ChildItem -LiteralPath $extract -Recurse -File -Filter "droute.exe" | Select-Object -First 1
        if(-not $installer){throw "В архиве Droute не найден droute.exe."}

        Write-InstallStage 3 5 "Остановка Discord и удаление предыдущего ядра"
        Stop-Discord
        $roots=@(Get-DiscordBaseDirs | Select-Object -Unique)
        if($roots.Count -eq 0){throw "Не удалось определить корневые каталоги Discord."}

        New-Item -ItemType Directory -Path $DrouteLocalDir -Force | Out-Null
        Copy-Item -LiteralPath $installer.FullName -Destination (Join-Path $DrouteLocalDir "droute.exe") -Force
        $localInstaller=Join-Path $DrouteLocalDir "droute.exe"

        Write-InstallStage 4 5 "Установка Droute в Discord"
        foreach($root in $roots) {
            # Start-Process returns the actual process exit code reliably in both
            # Windows PowerShell 5.1 and PowerShell 7. A stale/null LASTEXITCODE
            # must not turn a successful Droute installation into a false error.
            $nativeArgs=@('--install','--path',[string]$root,'--host',[string]$network.SelectedHost,'--port',[string]$DrouteProxyPort)
            $argumentLine=($nativeArgs | ForEach-Object { ConvertTo-NativeArgument -Value ([string]$_) }) -join ' '
            $process=Start-Process -FilePath $localInstaller -ArgumentList $argumentLine -Wait -PassThru -NoNewWindow -ErrorAction Stop
            if($null -eq $process) {
                throw "Не удалось получить результат запуска установщика Droute для $root."
            }
            $exitCode=[int]$process.ExitCode
            if($exitCode -ne 0) {
                throw "Установка Droute завершилась с кодом $exitCode для $root."
            }
        }
        # Droute also uses version.dll. Keep the Droute file set in active folders,
        # but remove stale Drover files from old app-* folders.
        Remove-DroverArtifactsAfterDroute -Dirs $dirs
        foreach($dir in @(Get-ActiveDiscordDirs)) {
            if((Get-DrouteState -Dir $dir) -ne "Pesherkino") {
                throw "Проверка после установки Droute не пройдена: $dir"
            }
        }
        Save-DiscordEngine -Engine "droute"
        Write-InstallStage 5 5 "Готово"
        Write-C ("[OK] Droute установлен. SOCKS5: {0}:{1}" -f $network.SelectedHost,$DrouteProxyPort) Green
        Write-C "UDP ASSOCIATE согласован; фактическую передачу голосового UDP нужно отдельно проверить тестовым звонком." Gray
        return $true
    } catch {
        Show-ActionError -ErrorRecord $_ "Проверьте доступность SOCKS5 :4444, UDP relay и сохраните диагностический отчёт."
        return $false
    } finally { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
}

function Test-InstalledDiscordEngine {
    param([switch]$Startup)
    if ($Startup) { $script:InstalledEngineState = "Checking" }
    Show-Header
    Write-C "Проверяю файлы установленного ядра Discord..." Cyan

    # Discord keeps several app-* versions during updates. Inspect only the
    # numerically newest app folder in each installation root so stale files
    # from an older version cannot affect engine detection.
    $allDirs = @(Get-ActiveDiscordDirs)
    $dirs = New-Object System.Collections.Generic.List[string]
    $appGroups = @{}
    foreach ($dir in $allDirs) {
        $leaf = Split-Path -Leaf $dir
        if ($leaf -match '^app-(\d+(?:\.\d+)+)$') {
            $root = Split-Path -Parent $dir
            if (-not $appGroups.ContainsKey($root)) {
                $appGroups[$root] = New-Object System.Collections.Generic.List[object]
            }
            try {
                $version = [version]$Matches[1]
                $appGroups[$root].Add([pscustomobject]@{ Path=$dir; Version=$version })
            } catch {
                Write-C ("[!] Пропускаю папку с некорректной версией: " + $dir) Yellow
            }
        }
        else {
            Add-UniquePath -List $dirs -Path $dir
        }
    }

    foreach ($root in $appGroups.Keys) {
        $latest = $appGroups[$root] | Sort-Object Version -Descending | Select-Object -First 1
        if ($latest) {
            Add-UniquePath -List $dirs -Path $latest.Path
            Write-C ("[*] Проверяю актуальную версию Discord: app-{0}" -f $latest.Version) Gray
        }
    }

    if ($dirs.Count -eq 0) {
        $script:InstalledEngineState = "NotInstalled"
        Write-C "Discord не найден: ядро Discord Fix не установлено. Настройка ядра не изменена." Yellow
        return
    }

    $drouteDirs = New-Object System.Collections.Generic.List[string]
    $droverDirs = New-Object System.Collections.Generic.List[string]
    $partialDirs = New-Object System.Collections.Generic.List[string]

    foreach ($dir in $dirs) {
        $hasDrouteDll = Test-Path -LiteralPath (Join-Path $dir "droute.dll") -PathType Leaf
        $hasWeaveDll = Test-Path -LiteralPath (Join-Path $dir "weave_proxy.dll") -PathType Leaf
        $hasDroverPacket = Test-Path -LiteralPath (Join-Path $dir "drover-packet.bin") -PathType Leaf
        $iniPath = Join-Path $dir "drover.ini"
        $hasOwnedDroverIni = $false

        if (Test-Path -LiteralPath $iniPath -PathType Leaf) {
            try {
                $ini = Get-Content -LiteralPath $iniPath -Raw -ErrorAction Stop
                foreach ($hostName in (@($ProxyServers) + @($ProxyFallbackIps))) {
                    if ($ini -match [regex]::Escape($hostName)) {
                        $hasOwnedDroverIni = $true
                        break
                    }
                }
            } catch {}
        }

        $isDroute = $hasDrouteDll -and $hasWeaveDll
        $isDrover = $hasDroverPacket -or $hasOwnedDroverIni

        # A complete Droute installation is authoritative in the current app
        # folder. Drover markers can remain after an interrupted engine switch;
        # they must not make a healthy Droute install look ambiguous.
        if ($isDroute) {
            $drouteDirs.Add($dir)
            if ($isDrover) {
                Write-C ("[!] В актуальной папке найдены устаревшие маркеры Drover; приоритет у полного набора Droute: {0}" -f $dir) Yellow
            }
        }
        elseif ($isDrover) {
            $droverDirs.Add($dir)
        }
        elseif ($hasDrouteDll -or $hasWeaveDll -or
            (Test-Path -LiteralPath $iniPath -PathType Leaf) -or
            $hasDroverPacket) {
            $partialDirs.Add($dir)
        }
    }

    foreach ($dir in $drouteDirs) { Write-C ("[Droute] " + $dir) Green }
    foreach ($dir in $droverDirs) { Write-C ("[Drover] " + $dir) Green }
    foreach ($dir in $partialDirs) { Write-C ("[Неоднозначно] " + $dir) Yellow }

    if ($drouteDirs.Count -eq 0 -and $droverDirs.Count -eq 0 -and $partialDirs.Count -eq 0) {
        $script:InstalledEngineState = "NotInstalled"
        Write-C "Ядро Discord Fix не установлено. Можно выбрать «Настроить подключение» в главном меню." Yellow
        return
    }

    if ($partialDirs.Count -gt 0 -or
        ($drouteDirs.Count -gt 0 -and $droverDirs.Count -gt 0)) {
        $script:InstalledEngineState = "Partial"
        Write-C "Не удалось однозначно определить одно установленное ядро. Настройка не изменена." Yellow
        Write-C "Проверьте установку или сохраните диагностический отчёт для поддержки." Gray
        return
    }

    $detected = if ($drouteDirs.Count -gt 0) { "droute" } else { "drover" }
    $script:InstalledEngineState = "Installed"
    $previous = $script:Engine
    if ($previous -ne $detected) {
        Save-DiscordEngine -Engine $detected
        if ($detected -eq "droute") {
            $script:ProxyHost = $DrouteProxyServers[0]
            $script:ProxyUri = "socks5://" + $script:ProxyHost + ":" + $DrouteProxyPort
        }
        else {
            $script:ProxyHost = $ProxyServers[0]
            $script:ProxyUri = "http://" + $script:ProxyHost + ":" + $ProxyPort
        }
        Write-C ("[OK] Настройка исправлена: {0} → {1}." -f $previous.ToUpperInvariant(),$detected.ToUpperInvariant()) Green
    }
    else {
        Write-C ("[OK] Обнаружено установленное ядро: " + $detected.ToUpperInvariant() + ". Настройка уже корректна.") Green
    }

    Show-Header
    Write-C ("Текущее ядро Discord Fix: " + $(if ($detected -eq "droute") { "Droute · SOCKS5" } else { "Drover · HTTP" })) Green
}

function Select-DiscordEngine {
    Show-Header
    Write-C ("Текущее ядро: " + $script:Engine.ToUpperInvariant()) Cyan
    Write-Host ""
    Write-C "1. Drover — HTTP proxy :5555 (по умолчанию)" White
    Write-C "2. Droute — SOCKS5 :4444 (нужен UDP ASSOCIATE)" White
    $choice=Read-Host "Выберите ядро"
    if($choice -notin @("1","2")){Write-C "Выбор отменён." Gray;return}
    $next=if($choice -eq "1"){"drover"}else{"droute"}
    if($next -eq $script:Engine){Write-C "Это ядро уже выбрано." Gray;return}
    if((Read-Host "Переключить ядро и переустановить компоненты? (ДА)") -ine "ДА"){return}

    $previous=$script:Engine
    $script:Engine=$next
    $ok=$false
    if($next -eq "droute"){$ok=Deploy-Droute -Mode Repair}
    else{$ok=Deploy-Drover -Mode Repair}
    if(-not $ok){$script:Engine=$previous;return}
    Save-DiscordEngine -Engine $next
}


function Deploy-Drover {
    param(
        [ValidateSet("Install","Repair")]
        [string]$Mode,
        [switch]$ContinueInstallation
    )

    if ($script:Engine -eq "droute") { return (Deploy-Droute -Mode $Mode -ContinueInstallation:$ContinueInstallation) }
    if (-not $ContinueInstallation) { Show-Header }

    $newDiscord = $false
    $combined = [bool]$ContinueInstallation
    $dirs = @(Get-DiscordDirs)
    if ($dirs.Count -eq 0 -and $Mode -eq "Install") {
        Write-C "[*] Discord не найден. Сначала устанавливаю приложение." Cyan
        if (-not (Install-DiscordApplication)) { return $false }
        $newDiscord = $true
        $combined = $true
        $dirs = @(Get-DiscordDirs)
    }

    $steps = if ($combined) { 7 } else { 4 }
    $offset = if ($combined) { 3 } else { 0 }
    Write-InstallStage (1 + $offset) $steps "Проверка подключения и DNS"
    $null = Invoke-NetherusDnsRepair
    if (-not (Test-PesherkinoProxy)) {
        Add-DiagnosticError -Message ("Прокси-проверка не пройдена. Подробности LastDiagnostic: " + (($script:LastDiagnostic | ForEach-Object { "$($_.Name): success=$($_.Good); code=$($_.Code); detail=$($_.Detail)" }) -join " | ")) -Context "Установка/восстановление Discord остановлена: прокси недоступен"
        Write-Host ""
        Write-C "Поддержка: @pesherkino_support" Yellow
        if (-not $script:AutoUploadAttempted) { $script:AutoUploadAttempted = $true; Send-DiagnosticReport -Reason "Прокси недоступен" | Out-Null }
        return $false
    }

    if ($dirs.Count -eq 0) {
        Add-DiagnosticError -Message "Discord Stable / PTB / Canary не найден. Проверены стандартные пути, реестр Windows и Discord URI registration." -Context "Установка или восстановление Discord не может продолжиться"
        Write-Host ""
        Write-C "[ERROR] Discord Stable / PTB / Canary не найден." Red
        Write-C "Проверены стандартные пути, реестр Windows и Discord URI registration." DarkGray
        Write-C "Выберите «Установить Discord» в меню." Yellow
        if (-not $script:AutoUploadAttempted) { $script:AutoUploadAttempted = $true; Send-DiagnosticReport -Reason "Discord не найден" | Out-Null }
        return $false
    }

    Write-Host ""
    Write-C ("[*] Найдено папок Discord: " + $dirs.Count) Cyan

    foreach ($dir in $dirs) {
        $state = Get-DroverState -Dir $dir

        switch ($state) {
            "Pesherkino"        { Write-C ("[Pesherkino] " + $dir) Green }
            "OtherDrover"       { Write-C ("[Другой Drover -> будет заменён] " + $dir) Yellow }
            "Partial"           { Write-C ("[Неполная установка -> будет исправлена] " + $dir) Yellow }
            "PesherkinoPartial" { Write-C ("[Pesherkino неполный -> будет исправлен] " + $dir) Yellow }
            default             { Write-C ("[Новая установка] " + $dir) DarkGray }
        }
    }

    Stop-Discord
    $work = Join-Path ([IO.Path]::GetTempPath()) ("pesherkino-drover-" + [Guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Path $work -Force | Out-Null

    try {
        Write-InstallStage (2 + $offset) $steps "Загрузка компонентов подключения"
        $files = Download-Drover -WorkDir $work
        $roots = @(Get-DiscordBaseDirs | Select-Object -Unique)
        Remove-DrouteInstallation -Roots $roots | Out-Null
        Write-InstallStage (3 + $offset) $steps "Настройка подключения"
        $ini = "[drover]" + [Environment]::NewLine + "proxy = " + $ProxyUri + [Environment]::NewLine
        $count = 0

        foreach ($dir in $dirs) {
            Write-C ("[*] " + $dir) Cyan

            [IO.File]::WriteAllText(
                (Join-Path $dir "drover.ini"),
                $ini,
                [Text.Encoding]::ASCII
            )

            Copy-Item -Path $files.Dll -Destination (Join-Path $dir "version.dll") -Force

            $packetPath = Join-Path $dir "drover-packet.bin"

            if ($files.Packet) {
                Copy-Item -Path $files.Packet -Destination $packetPath -Force
            }
            elseif (Test-Path $packetPath) {
                Remove-Item -LiteralPath $packetPath -Force -ErrorAction SilentlyContinue
            }

            $count++
        }

        Save-LocalCopy

        Write-Host ""
        if ($Mode -eq "Repair") {
            Write-C "[OK] Подключение восстановлено." Green
        }
        else {
            Write-C "[OK] Подключение Pesherkino настроено." Green
        }

        Save-DiscordEngine -Engine "drover"
        Write-C ("[OK] Версия компонентов подключения: " + $files.Version) Green
        Write-C ("[OK] Обработано папок Discord: " + $count) Green
        Write-Host ""
        Write-InstallStage $steps $steps "Готово. Discord готов к запуску"
        Write-C "Откройте Discord обычным способом или основным действием в меню." White
        if ($newDiscord) {
            try { Start-DiscordForLogin }
            catch { Show-ActionError -ErrorRecord $_ "Запустите Discord вручную или выберите «Восстановить подключение»." }
        }
        return $true
    }
    catch {
        Write-Host ""
        Show-ActionError -ErrorRecord $_
        return $false
    }
    finally {
        Remove-Item -Path $work -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Uninstall-PesherkinoDiscord {
    Show-Header
    Write-C "Будут удалены компоненты и настройки Drover и Droute." Yellow
    Write-C "Сам Discord останется установленным." White
    if((Read-Host "Для подтверждения введите ДА") -ine "ДА") {
        Write-C "Удаление отменено." Gray
        return
    }

    $dirs=@(Get-DiscordDirs)
    if($dirs.Count -eq 0){Write-C "Папки Discord не найдены. Удалять нечего." Yellow;return}
    Stop-Discord

    try {
        $roots=@(Get-DiscordBaseDirs | Select-Object -Unique)

        # Remove both engines regardless of the currently selected engine.
        # Droute is detected by its companion DLLs; Drover by its own ini
        # containing one of this installer's configured proxy endpoints.
        Write-C "[1/4] Удаление компонентов Droute..." Cyan
        Remove-DrouteInstallation -Roots $roots | Out-Null

        Write-C "[2/4] Удаление компонентов Drover..." Cyan
        Remove-DroverArtifacts -Dirs $dirs

        # Remove only Pesherkino-owned local installer/configuration folders.
        Write-C "[3/4] Удаление локальных настроек Pesherkino..." Cyan
        foreach($localPath in @($LocalDir,$DrouteLocalDir,$EngineConfigDir)) {
            if(Test-Path -LiteralPath $localPath -PathType Container) {
                Remove-Item -LiteralPath $localPath -Recurse -Force -ErrorAction Stop
            }
        }
        $script:Engine="drover"

        # Verify that neither supported engine remains in the Discord folders.
        $remainingDroute=@(
            foreach($dir in @(Get-DiscordDirs)) {
                foreach($name in @("droute.dll","weave_proxy.dll")) {
                    $file=Join-Path $dir $name
                    if(Test-Path -LiteralPath $file -PathType Leaf){$file}
                }
            }
        )
        if($remainingDroute.Count -gt 0) {
            throw ("Остались компоненты Droute: " + ($remainingDroute -join ", "))
        }

        $remainingDrover=@(
            foreach($dir in @(Get-DiscordDirs)) {
                $packetPath=Join-Path $dir "drover-packet.bin"
                if(Test-Path -LiteralPath $packetPath -PathType Leaf) {
                    $packetPath
                    continue
                }
                $iniPath=Join-Path $dir "drover.ini"
                if(-not (Test-Path -LiteralPath $iniPath -PathType Leaf)){continue}
                try {
                    $ini=Get-Content -LiteralPath $iniPath -Raw -ErrorAction Stop
                    foreach($hostName in @($ProxyServers)+@($ProxyFallbackIps)) {
                        if($ini -match [regex]::Escape($hostName)){$iniPath;break}
                    }
                } catch {}
            }
        )
        if($remainingDrover.Count -gt 0) {
            throw ("Остались настройки Drover: " + ($remainingDrover -join ", "))
        }

        Write-C "[4/4] Проверка завершена." Green
        Write-C "[OK] Подключение Pesherkino удалено (Drover и Droute). Сам Discord не затронут." Green
    } catch {
        Show-ActionError -ErrorRecord $_ "Закройте Discord полностью и повторите удаление. Сторонние файлы и сам Discord не удаляются."
    }
}
function Get-ActiveDiscordDirs {
    $groups = @(Get-DiscordDirs) | Group-Object {
        if ((Split-Path -Leaf $_) -like "app-*") { Split-Path -Parent $_ } else { $_ }
    }
    foreach ($group in $groups) {
        $group.Group | Sort-Object {
            try { [version](Split-Path -Leaf $_).Substring(4) } catch { [version]"0.0" }
        } -Descending | Select-Object -First 1
    }
}

function Get-ProxySnapshot {
    param([switch]$Refresh)
    if($script:Engine -eq "droute"){return (Get-DrouteProxySnapshot -Refresh:$Refresh)}
    if (-not $Refresh -and $script:ProxySnapshot -and
        ([DateTime]::UtcNow - $script:ProxySnapshot.CheckedAt).TotalSeconds -lt 30) {
        return $script:ProxySnapshot
    }
    $candidates = @()
    # Сначала проверяются endpoints по доменам. IP-резерв проверяется только,
    # если ни один доменный адрес не прошёл полный набор проверок.
    foreach ($candidateHost in $ProxyServers) {
        $watch = [Diagnostics.Stopwatch]::StartNew()
        $discord = Test-ProxyConnect -TargetHost "discord.com" -ProxyServer $candidateHost
        $api = $null
        $blocked = $null
        if ($discord.Success) {
            $api = Test-ProxyDiscordApi -ProxyServer $candidateHost
            if ($api.Success) {
                $blocked = Test-ProxyConnect -TargetHost "example.com" -ProxyServer $candidateHost
            }
        }
        $valid = ($discord.Success -and $api -and $api.Success -and $blocked -and $blocked.StatusCode -eq 403)
        if (-not $discord.Success) { $detail = $discord.StatusLine }
        elseif (-not $api -or -not $api.Success) { $detail = if ($api) { $api.StatusLine } else { "Discord API не проверен" } }
        elseif (-not $blocked -or $blocked.StatusCode -ne 403) { $detail = "Фильтр example.com не подтвердил HTTP 403" }
        else { $detail = "Все проверки пройдены" }
        $watch.Stop()
        $candidates += [pscustomobject]@{
            Host = $candidateHost
            Uri = "http://" + $candidateHost + ":" + $ProxyPort
            Success = [bool]$valid
            Discord = $discord
            Api = $api
            Blocked = $blocked
            LatencyMs = [int]$watch.ElapsedMilliseconds
            Detail = $detail
        }
    }

    if (@($candidates | Where-Object { $_.Success }).Count -eq 0) {
        Write-C "[Proxy] Доменные endpoints не прошли проверку. Перехожу на резервные IP:5555." Yellow
        foreach ($candidateHost in $ProxyFallbackIps) {
            $watch = [Diagnostics.Stopwatch]::StartNew()
            $discord = Test-ProxyConnect -TargetHost "discord.com" -ProxyServer $candidateHost
            $api = $null
            $blocked = $null
            if ($discord.Success) {
                $api = Test-ProxyDiscordApi -ProxyServer $candidateHost
                if ($api.Success) {
                    $blocked = Test-ProxyConnect -TargetHost "example.com" -ProxyServer $candidateHost
                }
            }
            $valid = ($discord.Success -and $api -and $api.Success -and $blocked -and $blocked.StatusCode -eq 403)
            if (-not $discord.Success) { $detail = $discord.StatusLine }
            elseif (-not $api -or -not $api.Success) { $detail = if ($api) { $api.StatusLine } else { "Discord API не проверен" } }
            elseif (-not $blocked -or $blocked.StatusCode -ne 403) { $detail = "Фильтр example.com не подтвердил HTTP 403" }
            else { $detail = "Все проверки пройдены (резервный IP)" }
            $watch.Stop()
            $candidates += [pscustomobject]@{
                Host = $candidateHost
                Uri = "http://" + $candidateHost + ":" + $ProxyPort
                Success = [bool]$valid
                Discord = $discord
                Api = $api
                Blocked = $blocked
                LatencyMs = [int]$watch.ElapsedMilliseconds
                Detail = $detail
            }
        }
    }
    $selected = $null
    if ($script:ManualProxyHost) { $selected = $candidates | Where-Object { $_.Success -and $_.Host -eq $script:ManualProxyHost } | Select-Object -First 1 }
    if (-not $selected) { $script:ManualProxyHost = $null; $selected = $candidates | Where-Object { $_.Success } | Sort-Object LatencyMs | Select-Object -First 1 }
    $first = $candidates | Select-Object -First 1
    if ($selected) {
        $script:ProxyHost = $selected.Host
        $script:ProxyUri = $selected.Uri
        $state = "Работает · " + $selected.Host + " · " + $selected.LatencyMs + " мс"
        $color = [ConsoleColor]::Green
        $discordResult = $selected.Discord
        $blockedResult = $selected.Blocked
    }
    else {
        $script:ProxyHost = $ProxyServers[0]
        $script:ProxyUri = "http://" + $script:ProxyHost + ":" + $ProxyPort
        $state = "Нет подходящего прокси"
        $color = [ConsoleColor]::Red
        $discordResult = if ($first) { $first.Discord } else { $null }
        $blockedResult = if ($first) { $first.Blocked } else { $null }
    }
    $script:ProxyCandidates = $candidates
    $script:ProxySnapshot = [pscustomobject]@{
        CheckedAt = [DateTime]::UtcNow
        Candidates = $candidates
        SelectedHost = $(if ($selected) { $selected.Host } else { $null })
        SelectedLatencyMs = $(if ($selected) { $selected.LatencyMs } else { 0 })
        Discord = $discordResult
        Blocked = $blockedResult
        State = $state
        Color = $color
    }
    return $script:ProxySnapshot
}
# DNS auto-repair: only invoked during Install/Repair, not during menu rendering.
function Test-NetherusDnsName {
    param([Parameter(Mandatory=$true)][string]$Name, [string]$Server)

    try {
        $params = @{
            Name = $Name
            Type = "A"
            DnsOnly = $true
            QuickTimeout = $true
            ErrorAction = "Stop"
        }
        if (-not [string]::IsNullOrWhiteSpace($Server)) { $params.Server = $Server }
        $answers = @(Resolve-DnsName @params | Where-Object {
            $_.Type -eq "A" -and -not [string]::IsNullOrWhiteSpace([string]$_.IPAddress)
        })
        return ($answers.Count -gt 0)
    }
    catch { return $false }
}

function Invoke-NetherusDnsRepair {
    Write-C "[DNS] Проверяю DNS перед восстановлением Discord..." Cyan

    $names = @("discord.com", "gateway.discord.gg")
    $names += @($ProxyServers)
    $names += @($DrouteProxyServers)
    $names = @($names |
        Where-Object { -not [string]::IsNullOrWhiteSpace($_) } |
        Select-Object -Unique)

    $failed = @()
    foreach ($name in $names) {
        if (Test-NetherusDnsName -Name $name) {
            Write-C ("[DNS OK] " + $name) Green
        }
        else {
            Write-C ("[DNS !] Не разрешается: " + $name) Yellow
            $failed += $name
        }
    }

    if ($failed.Count -eq 0) {
        Write-C "[DNS] Текущие DNS работают. Настройки не изменяю." Green
        return $true
    }

    Write-C "[DNS] Проверяю альтернативные DNS-серверы..." Yellow
    $dnsPools = @(
        [pscustomobject]@{ Name = "Google"; Servers = @("8.8.8.8", "8.8.4.4") },
        [pscustomobject]@{ Name = "Quad9"; Servers = @("9.9.9.9", "149.112.112.112") },
        [pscustomobject]@{ Name = "Cloudflare"; Servers = @("1.1.1.1", "1.0.0.1") }
    )

    $workingPool = $null
    foreach ($pool in $dnsPools) {
        $poolWorks = $true
        foreach ($name in $names) {
            foreach ($server in $pool.Servers) {
                if (-not (Test-NetherusDnsName -Name $name -Server $server)) {
                    $poolWorks = $false
                    break
                }
            }
            if (-not $poolWorks) { break }
        }
        if ($poolWorks) {
            $workingPool = $pool
            Write-C ("[DNS OK] " + $pool.Name + " DNS: " + ($pool.Servers -join ", ")) Green
            break
        }
        else {
            Write-C ("[DNS !] " + $pool.Name + " не прошёл проверку всех адресов.") DarkGray
        }
    }

    if (-not $workingPool) {
        Write-C "[DNS] Не найден альтернативный DNS, который разрешает все проверяемые домены. Сетевые настройки не изменены." Red
        return $false
    }

    # Select only an UP physical adapter with an IPv4 default route.
    # VPN, Docker, WSL and other virtual adapters are intentionally excluded.
    $selectedAdapter = $null
    try {
        $physicalAdapters = @(Get-NetAdapter -Physical -ErrorAction Stop | Where-Object { $_.Status -eq "Up" })
        $defaultRoutes = @(Get-NetRoute -DestinationPrefix "0.0.0.0/0" -AddressFamily IPv4 -ErrorAction Stop)
        $routeCandidates = @()

        foreach ($route in $defaultRoutes) {
            $adapter = $physicalAdapters | Where-Object { $_.InterfaceIndex -eq $route.InterfaceIndex } | Select-Object -First 1
            if (-not $adapter) { continue }
            $ipInterface = Get-NetIPInterface -InterfaceIndex $route.InterfaceIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue
            $interfaceMetric = if ($ipInterface) { [int]$ipInterface.InterfaceMetric } else { 0 }
            $routeCandidates += [pscustomobject]@{
                Adapter = $adapter
                Metric = [int]$route.RouteMetric + $interfaceMetric
            }
        }
        $selectedAdapter = $routeCandidates | Sort-Object Metric | Select-Object -First 1 -ExpandProperty Adapter
    }
    catch {
        Add-DiagnosticError -ErrorRecord $_ -Context "DNS: выбор интерфейса"
        Write-C ("[DNS] Не удалось определить физический интерфейс с маршрутом в интернет: " + $_.Exception.Message) Yellow
        return $false
    }

    if (-not $selectedAdapter) {
        Write-C "[DNS] Не найден активный физический интерфейс с IPv4-маршрутом по умолчанию. Виртуальные интерфейсы не трогаю." Yellow
        return $false
    }

    $interfaceIndex = [int]$selectedAdapter.InterfaceIndex
    $interfaceAlias = [string]$selectedAdapter.Name
    $originalServers = @()
    try {
        $dnsInfo = Get-DnsClientServerAddress -InterfaceIndex $interfaceIndex -AddressFamily IPv4 -ErrorAction Stop
        $originalServers = @($dnsInfo.ServerAddresses | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) })
    }
    catch {
        Add-DiagnosticError -ErrorRecord $_ -Context "DNS: чтение настроек интерфейса"
        Write-C ("[DNS] Не удалось прочитать исходные DNS интерфейса " + $interfaceAlias + ": " + $_.Exception.Message) Yellow
        return $false
    }

    # Keep a first-run snapshot so the user's previous DNS settings are not lost.
    $backupPath = Join-Path $env:LOCALAPPDATA "Pesherkino\DNSFix\dns-backup.json"
    try {
        if (-not (Test-Path -LiteralPath $backupPath)) {
            $backupDir = Split-Path -Parent $backupPath
            New-Item -ItemType Directory -Path $backupDir -Force | Out-Null
            $backup = [pscustomobject]@{
                SavedAt = [DateTime]::Now.ToString("o")
                InterfaceAlias = $interfaceAlias
                InterfaceIndex = $interfaceIndex
                OriginalServers = @($originalServers)
                WasAutomatic = ($originalServers.Count -eq 0)
            }
            $backup | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $backupPath -Encoding UTF8
        }
    }
    catch {
        Add-DiagnosticError -ErrorRecord $_ -Context "DNS: резервное копирование"
        Write-C ("[DNS] Не удалось сохранить резервную копию DNS: " + $_.Exception.Message) Yellow
        return $false
    }

    Write-C ("[DNS] Переключаю DNS только на физическом интерфейсе " + $interfaceAlias + " (ifIndex " + $interfaceIndex + ").") Cyan
    try {
        Set-DnsClientServerAddress -InterfaceIndex $interfaceIndex -ServerAddresses $workingPool.Servers -ErrorAction Stop
        Clear-DnsClientCache

        $postCheck = $true
        foreach ($name in $names) {
            if (-not (Test-NetherusDnsName -Name $name)) {
                $postCheck = $false
                Write-C ("[DNS !] После переключения всё ещё не разрешается: " + $name) Yellow
            }
        }

        if ($postCheck) {
            Write-C ("[DNS OK] DNS восстановлен: " + ($workingPool.Servers -join ", ")) Green
            Write-C ("[DNS] Предыдущие настройки сохранены: " + $backupPath) Gray
            Write-C "[DNS] Изменение DNS постоянное до ручного возврата настроек." Yellow
            return $true
        }

        Write-C "[DNS] Контрольная проверка не прошла. Возвращаю исходные DNS настройки интерфейса." Yellow
        if ($originalServers.Count -gt 0) {
            Set-DnsClientServerAddress -InterfaceIndex $interfaceIndex -ServerAddresses $originalServers -ErrorAction Stop
        }
        else {
            Set-DnsClientServerAddress -InterfaceIndex $interfaceIndex -ResetServerAddresses -ErrorAction Stop
        }
        Clear-DnsClientCache
        return $false
    }
    catch {
        Add-DiagnosticError -ErrorRecord $_ -Context "DNS: изменение настроек"
        Write-C ("[DNS] Не удалось изменить DNS. Возможно, нужны права администратора: " + $_.Exception.Message) Red
        try {
            if ($originalServers.Count -gt 0) {
                Set-DnsClientServerAddress -InterfaceIndex $interfaceIndex -ServerAddresses $originalServers -ErrorAction Stop
            }
            else {
                Set-DnsClientServerAddress -InterfaceIndex $interfaceIndex -ResetServerAddresses -ErrorAction Stop
            }
            Clear-DnsClientCache
        }
        catch {}
        return $false
    }
}

function Get-SystemSummary {
    $isAdmin = $false
    try {
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        $principal = New-Object Security.Principal.WindowsPrincipal($identity)
        $isAdmin = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch {}
    $windows = "Windows"
    try { $windows = (Get-CimInstance Win32_OperatingSystem -ErrorAction Stop).Caption } catch {
        try { $windows = [Environment]::OSVersion.Version.ToString() } catch {}
    }
    $adminLabel = if ($isAdmin) { "Администратор" } else { "обычный запуск" }
    $winState = "$windows · $adminLabel"
    $networkOk=$false; $dnsOk=$false
    # Не используем Test-NetConnection: он выводит собственный progress UI поверх TUI меню.
    # Проверяем TCP напрямую, с ограниченным таймаутом и без вывода в консоль.
    $tcp = $null
    $connectResult = $null
    try {
        $tcp = New-Object System.Net.Sockets.TcpClient
        $connectResult = $tcp.BeginConnect("1.1.1.1",443,$null,$null)
        if ($connectResult.AsyncWaitHandle.WaitOne(1800,$false)) {
            $tcp.EndConnect($connectResult)
            $networkOk = $true
        }
    } catch {
        $networkOk = $false
    } finally {
        if ($connectResult -and $connectResult.AsyncWaitHandle) {
            $connectResult.AsyncWaitHandle.Close()
        }
        if ($tcp) { $tcp.Close() }
    }
    try { $dnsOk=([System.Net.Dns]::GetHostAddresses("discord.com").Count -gt 0) } catch {}
    $internetLabel = if ($networkOk) { "доступен" } else { "нет" }
    $dnsLabel = if ($dnsOk) { "OK" } else { "ошибка" }
    $netState = "Интернет: $internetLabel · DNS: $dnsLabel"
    $windowsColor = [ConsoleColor]::Yellow
    if ($isAdmin) { $windowsColor = [ConsoleColor]::Green }
    $networkColor = [ConsoleColor]::Red
    if ($networkOk -and $dnsOk) { $networkColor = [ConsoleColor]::Green }
    return [pscustomobject]@{ Windows=$winState; WindowsColor=$windowsColor; Network=$netState; NetworkColor=$networkColor }
}

function Select-ProxyServer {
    Show-Header
    Write-C "Проверяю доступность прокси-серверов..." Cyan
    $snapshot = Get-ProxySnapshot -Refresh
    foreach($candidate in $script:ProxyCandidates) {
        $color=if($candidate.Success){[ConsoleColor]::Green}else{[ConsoleColor]::Red}
        $mark=if($candidate.Host -eq $script:ProxyHost){" ← выбран"}else{""}
        $availabilityLabel = if ($candidate.Success) { "доступен" } else { "ошибка" }
        Write-C ("{0} · {1} · {2} мс{3}" -f $candidate.Host,$availabilityLabel,$candidate.LatencyMs,$mark) $color
        if(-not $candidate.Success){Write-C ("  "+$candidate.Detail) DarkGray}
    }
    $available=@($script:ProxyCandidates|Where-Object {$_.Success})
    if($available.Count -eq 0){Write-C "Нет доступных серверов." Red;return}
    Write-Host ""
    Write-C "Введите номер сервера или Enter для автоматического выбора:" Yellow
    for($i=0;$i -lt $available.Count;$i++){Write-C ("{0}. {1} ({2} мс)" -f ($i+1),$available[$i].Host,$available[$i].LatencyMs) White}
    $choice=Read-Host
    if([string]::IsNullOrWhiteSpace($choice)){return}
    $index=0
    if([int]::TryParse($choice,[ref]$index) -and $index -ge 1 -and $index -le $available.Count){
        $selected=$available[$index-1]
        $script:ProxyHost=$selected.Host;$script:ProxyUri=$selected.Uri
        if($script:Engine -eq "droute"){$script:ManualDrouteProxyHost=$selected.Host}
        else{$script:ManualProxyHost=$selected.Host}
        $script:ProxySnapshot.SelectedHost=$selected.Host
        $script:ProxySnapshot.SelectedLatencyMs=$selected.LatencyMs
        $script:ProxySnapshot.State="Работает · $($selected.Host) · $($selected.LatencyMs) мс"
        $script:ProxySnapshot.Color=[ConsoleColor]::Green
        Write-C "Выбран сервер $($selected.Host)." Green
    } else {Write-C "Некорректный выбор." Yellow}
}

function Get-MenuSnapshot {
    param([switch]$RefreshNetwork, [switch]$SkipNetwork)
    $dirs = @(Get-ActiveDiscordDirs)
    $states = @($dirs | ForEach-Object { Get-DroverState -Dir $_ })
    $primaryLabel = "Установить Discord"
    $primaryHint = "И настроить подключение"
    $primaryAction = "InstallDiscord"
    $droverState = "Не настроено"
    $droverColor = [ConsoleColor]::Gray
    if ($dirs.Count -gt 0) {
        $primaryLabel = "Настроить подключение"; $primaryHint = "Через прокси Pesherkino"; $primaryAction = "Install"
        if (@($states | Where-Object { $_ -ne "Pesherkino" }).Count -eq 0) {
            $droverState = "Настроено"; $droverColor = [ConsoleColor]::Green
            $primaryLabel = "Открыть Discord"; $primaryHint = "Войти в аккаунт или продолжить"; $primaryAction = "Launch"
        }
        elseif ($states -contains "Pesherkino" -or $states -contains "PesherkinoPartial" -or $states -contains "Partial") {
            $droverState = "Нужно восстановить"; $droverColor = [ConsoleColor]::Yellow
            $primaryLabel = "Восстановить подключение"; $primaryHint = "Настроить актуальную версию"; $primaryAction = "Repair"
        }
        elseif ($states -contains "OtherDrover") { $droverState = "Другие настройки"; $droverColor = [ConsoleColor]::Yellow }
        # A Discord update creates a new app-* directory without our files.
        elseif (@(Get-DiscordDirs | Where-Object { (Get-DroverState -Dir $_) -eq "Pesherkino" }).Count -gt 0) {
            $droverState = "Нужно восстановить"; $droverColor = [ConsoleColor]::Yellow
            $primaryLabel = "Восстановить подключение"; $primaryHint = "После обновления Discord"; $primaryAction = "Repair"
        }
    }
    $telegramWeb = Get-TelegramWebState
    $telegramWebState = if ($telegramWeb.IsActive) { "Установлен · активен" } else { "Не установлен" }
    $telegramWebColor = if ($telegramWeb.IsActive) { [ConsoleColor]::Green } else { [ConsoleColor]::Gray }
    $network = $script:ProxySnapshot
    if (-not $SkipNetwork) { $network = Get-ProxySnapshot -Refresh:$RefreshNetwork }
    return [pscustomobject]@{
        ProxyState = $(if ($network) { $network.State } else { "Не проверен" })
        SystemState = (Get-SystemSummary).Windows
        SystemColor = (Get-SystemSummary).WindowsColor
        NetworkState = (Get-SystemSummary).Network
        NetworkColor = (Get-SystemSummary).NetworkColor
        ProxyColor = $(if ($network) { $network.Color } else { [ConsoleColor]::Gray })
        DiscordState = $(if ($dirs.Count -gt 0) { "Установлен · вариантов: " + $dirs.Count } else { "Не установлен" })
        DiscordColor = $(if ($dirs.Count -gt 0) { [ConsoleColor]::Green } else { [ConsoleColor]::Gray })
        TelegramWebState = $telegramWebState
        TelegramWebColor = $telegramWebColor
        DroverState = $droverState; DroverColor = $droverColor
        PrimaryLabel = $primaryLabel; PrimaryHint = $primaryHint; PrimaryAction = $primaryAction
        Directories = $dirs
    }
}

function Test-DiscordWebRequest {
    param([string]$Uri, [string]$Method = "Get")
    $oldTls = [Net.ServicePointManager]::SecurityProtocol
    try {
        [Net.ServicePointManager]::SecurityProtocol = $oldTls -bor [Net.SecurityProtocolType]::Tls12
        $response = Invoke-WebRequest -Uri $Uri -Method $Method -Proxy $ProxyUri -UseBasicParsing -TimeoutSec 20 -MaximumRedirection 8
        return [pscustomobject]@{ Success = $true; StatusCode = [int]$response.StatusCode; Detail = "HTTPS доступен" }
    }
    catch {
        $code = 0
        try { $code = [int]$_.Exception.Response.StatusCode } catch {}
        return [pscustomobject]@{ Success = $false; StatusCode = $code; Detail = Protect-ReportText $_.Exception.Message }
    }
    finally { [Net.ServicePointManager]::SecurityProtocol = $oldTls }
}

function Show-Status {
    Show-Header
    Write-C "Проверяю соединение. Это может занять около минуты." Cyan
    $network = Get-ProxySnapshot -Refresh
    if($script:Engine -eq "droute") {
        $gateway = Test-Socks5Connect -ProxyServer $network.SelectedHost -TargetHost "gateway.discord.gg" -TargetPort 443
        $api = Test-Socks5Connect -ProxyServer $network.SelectedHost -TargetHost "discord.com" -TargetPort 443
        $download = [pscustomobject]@{Success=$true;StatusCode=0;Detail="Загрузка установщика выполняется напрямую; проверка SOCKS5 клиента пройдена"}
    } else {
        $gateway = Test-ProxyConnect -TargetHost "gateway.discord.gg"
        $api = Test-DiscordWebRequest -Uri "https://discord.com/api/v10/gateway"
        $download = Test-DiscordWebRequest -Uri $DiscordDownloadUrl -Method Head
    }
    $script:LastDiagnostic = @(
        [pscustomobject]@{ Name = "Прокси → discord.com"; Good = $network.Discord.Success; Code = $network.Discord.StatusCode; Detail = $network.Discord.StatusLine },
        [pscustomobject]@{ Name = "Посторонние сайты запрещены"; Good = ($network.Blocked -and $network.Blocked.StatusCode -eq 403); Code = $(if ($network.Blocked) { $network.Blocked.StatusCode } else { 0 }); Detail = $(if ($network.Blocked) { $network.Blocked.StatusLine } else { "Не проверено: прокси недоступен" }) },
        [pscustomobject]@{ Name = "Gateway · CONNECT"; Good = $gateway.Success; Code = $gateway.StatusCode; Detail = $gateway.StatusLine },
        [pscustomobject]@{ Name = "API Discord · HTTPS"; Good = $api.Success; Code = $api.StatusCode; Detail = $api.Detail },
        [pscustomobject]@{ Name = "Установщик · HTTPS и CDN"; Good = $download.Success; Code = $download.StatusCode; Detail = $download.Detail }
    )
    Write-Host ""
    foreach ($check in $script:LastDiagnostic) {
        $mark = if ($check.Good) { "[OK]" } else { "[!]" }
        $color = if ($check.Good) { [ConsoleColor]::Green } else { [ConsoleColor]::Yellow }
        Write-C ("$mark " + $check.Name + " · HTTP " + $check.Code) $color
        if (-not $check.Good) { Write-C ("    " + $check.Detail) Gray }
    }
    $snapshot = Get-MenuSnapshot -SkipNetwork
    Write-C ("Discord: " + $snapshot.DiscordState) $snapshot.DiscordColor
    Write-C ("Подключение: " + $snapshot.DroverState) $snapshot.DroverColor
    Write-C "Проверка Gateway подтверждает CONNECT, вход и голос проверяются в приложении." Gray
    if (@($script:LastDiagnostic | Where-Object { -not $_.Good }).Count -gt 0) {
        Write-C "Что сделать: проверьте интернет, доступ к прокси и его список разрешённых доменов." Yellow
        Write-C "Для поддержки выберите «Сохранить отчёт»." Yellow
    }
}
function Save-DiagnosticReport {
    try {
        $folder = [Environment]::GetFolderPath([Environment+SpecialFolder]::MyDocuments)
        if ([string]::IsNullOrWhiteSpace($folder)) { $folder = Join-Path $env:LOCALAPPDATA "Pesherkino" }
        $folder = Join-Path $folder "Pesherkino-Reports"
        New-Item -ItemType Directory -Path $folder -Force | Out-Null
        $path = Join-Path $folder ("Pesherkino-Discord-" + [DateTime]::Now.ToString("yyyyMMdd-HHmmss-fff") + ".txt")
        $snapshot = Get-MenuSnapshot -SkipNetwork
        $lines = New-Object System.Collections.Generic.List[string]
        $lines.Add("PESHERKINO FIX | интерфейс 2.1")
        $lines.Add("Дата: " + [DateTimeOffset]::Now.ToString("o"))
        $lines.Add("PowerShell: " + $PSVersionTable.PSVersion)
        $lines.Add("ОС: " + [Environment]::OSVersion.Version + "; x64: " + [Environment]::Is64BitOperatingSystem)
        $activePort = if($script:Engine -eq "droute"){$DrouteProxyPort}else{$ProxyPort}
        $lines.Add("Ядро: " + $script:Engine)
        $lines.Add("Прокси: " + $ProxyHost + ":" + $activePort)
        $lines.Add("Discord: " + $snapshot.DiscordState + "; подключение: " + $snapshot.DroverState)
        foreach ($dir in $snapshot.Directories) { $lines.Add("Версия Discord: " + (Protect-ReportText $dir)) }
        $lines.Add(""); $lines.Add("Последняя диагностика:")
        if ($script:LastDiagnostic.Count -eq 0) { $lines.Add("Не выполнялась. Выберите «Проверить соединение» для подробностей.") }
        foreach ($check in $script:LastDiagnostic) {
            $lines.Add(("{0}: {1}; HTTP {2}; {3}" -f $check.Name,$check.Good,$check.Code,(Protect-ReportText $check.Detail)))
        }
        $lines.Add(""); $lines.Add("Подробные ошибки PowerShell:")
        if ($script:DiagnosticErrors.Count -eq 0) { $lines.Add("Зафиксированных исключений нет.") }
        foreach ($errorEntry in $script:DiagnosticErrors) { $lines.Add($errorEntry); $lines.Add("") }
        $lines.Add(""); $lines.Add("События этой сессии:")
        foreach ($event in $script:SessionEvents) { $lines.Add((Protect-ReportText $event)) }
        [IO.File]::WriteAllLines($path,$lines.ToArray(),(New-Object Text.UTF8Encoding($true)))
        Write-C "[OK] Отчёт сохранён:" Green
        Write-C $path White
        Write-C "Просмотрите файл и при необходимости отправьте его в @pesherkino_support." Gray
        return $path
    }
    catch { Add-DiagnosticError -ErrorRecord $_ -Context "Не удалось сохранить локальный диагностический отчёт"; Write-C ("Не удалось сохранить отчёт: " + $_.Exception.Message) Red }
}

function Get-CompatibilityHome {
    $path = Join-Path $LocalDir "Compatibility"
    [void][IO.Directory]::CreateDirectory($path)
    return $path
}

function New-CompatibilityBackup {
    param([string]$Kind)
    $name = $Kind + "-" + [DateTime]::UtcNow.ToString("yyyyMMdd-HHmmss") + "-" + [guid]::NewGuid().ToString("N").Substring(0,8)
    $path = Join-Path (Get-CompatibilityHome) $name
    [void][IO.Directory]::CreateDirectory($path)
    return $path
}

function Write-CompatibilityJson {
    param([string]$Path, [object]$Value)
    [IO.File]::WriteAllText($Path,($Value | ConvertTo-Json -Depth 64),(New-Object Text.UTF8Encoding($false)))
}

function ConvertTo-ProxyCidrs {
    param([string[]]$Addresses)
    $result = @()
    foreach ($address in $Addresses) {
        $ip = $null
        if (-not [Net.IPAddress]::TryParse($address.Trim(),[ref]$ip)) { throw "Некорректный IP прокси: $address" }
        $bytes = $ip.GetAddressBytes()
        if ($ip.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetwork) {
            # Reject FakeDNS/benchmark ranges, loopback and non-public answers.
            if ($bytes[0] -eq 0 -or $bytes[0] -eq 10 -or $bytes[0] -eq 127 -or $bytes[0] -ge 224 -or
                ($bytes[0] -eq 169 -and $bytes[1] -eq 254) -or ($bytes[0] -eq 172 -and $bytes[1] -ge 16 -and $bytes[1] -le 31) -or
                ($bytes[0] -eq 192 -and $bytes[1] -eq 168) -or ($bytes[0] -eq 198 -and $bytes[1] -ge 18 -and $bytes[1] -le 19)) {
                throw "DNS вернул локальный или FakeDNS IP $ip. Нужен настоящий публичный IP сервера прокси."
            }
            $result += $ip.ToString() + "/32"
        }
        elseif ($ip.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetworkV6) {
            if (($bytes[0] -band 0xE0) -ne 0x20 -or $ip.ScopeId -ne 0) { throw "Нужен публичный IPv6 прокси: $ip" }
            $result += $ip.ToString() + "/128"
        }
    }
    if (-not $result.Count) { throw "IP сервера прокси не указан." }
    return @($result | Sort-Object -Unique)
}

function Get-CompatibilityProxyCidrs {
    $addresses = @()
    try {
        $lookup = [Net.Dns]::GetHostAddressesAsync($ProxyHost)
        if (-not $lookup.Wait(5000)) { throw "DNS timeout" }
        $addresses = @($lookup.Result | ForEach-Object { $_.ToString() })
        $cidrs = @(ConvertTo-ProxyCidrs $addresses)
        Write-C ("IP прокси: " + ($cidrs -join ", ")) Gray
        return $cidrs
    }
    catch {
        Write-C "Не удалось получить настоящий IP прокси. Happ может подменять DNS." Yellow
        $answer = Read-Host "Укажите публичный IP сервера $ProxyHost (несколько через запятую), Enter — отмена"
        if ([string]::IsNullOrWhiteSpace($answer)) { return @() }
        return @(ConvertTo-ProxyCidrs ($answer -split '\s*,\s*'))
    }
}

function Read-HappRoutingProfile {
    param([string]$Text)
    $Text = $Text.Trim().TrimStart([char]0xFEFF)
    if ($Text -match '^happ://routing/(?:onadd|add)/([^\s]+)$') {
        $base64 = [Uri]::UnescapeDataString($Matches[1]).Replace('-','+').Replace('_','/')
        $base64 = $base64.PadRight($base64.Length + ((4 - $base64.Length % 4) % 4),'=')
        $Text = (New-Object Text.UTF8Encoding($false,$true)).GetString([Convert]::FromBase64String($base64))
    }
    if ($Text.Length -gt 262144) { throw "Профиль маршрутизации слишком большой." }
    $profile = $Text | ConvertFrom-Json
    if ($null -eq $profile -or $profile -isnot [pscustomobject] -or
        [string]::IsNullOrWhiteSpace([string]$profile.Name) -or $null -eq $profile.PSObject.Properties['GlobalProxy']) {
        throw "Нужен экспорт профиля маршрутизации Happ с Name и GlobalProxy, а не ключ VPN или подписка."
    }
    foreach ($key in @('inbounds','outbounds','routing','servers','password','token')) {
        if ($null -ne $profile.PSObject.Properties[$key]) { throw "Это конфигурация подключения. Экспортируйте только профиль маршрутизации Happ." }
    }
    foreach ($key in @('DirectSites','DirectIp','ProxySites','ProxyIp','BlockSites','BlockIp')) {
        $property = $profile.PSObject.Properties[$key]
        if ($property -and $null -ne $property.Value) {
            if ($property.Value -isnot [array]) { throw "Поле $key должно быть массивом." }
            foreach ($entry in $property.Value) { if ($entry -isnot [string]) { throw "Некорректное правило в $key." } }
        }
    }
    return $profile
}

function ConvertTo-HappRoutingLink {
    param([object]$Profile)
    $json = $Profile | ConvertTo-Json -Depth 64 -Compress
    return "happ://routing/add/" + [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($json))
}

function Add-HappProxyRules {
    param([object]$Profile, [string[]]$Cidrs)
    # Clone before editing: exported settings are also the rollback source.
    $copy = Read-HappRoutingProfile ($Profile | ConvertTo-Json -Depth 64)
    $domainRule = "full:" + $ProxyHost
    foreach ($pair in @(@{Key='DirectSites'; Values=@($domainRule)},@{Key='DirectIp'; Values=$Cidrs})) {
        $values = @($copy.($pair.Key) | Where-Object { $null -ne $_ }) + @($pair.Values)
        $copy | Add-Member NoteProperty $pair.Key @($values | Select-Object -Unique) -Force
    }
    # Only remove exact conflicting rules; broad geosite/geoip rules remain intact.
    foreach ($key in @('ProxySites','BlockSites')) {
        if ($copy.PSObject.Properties[$key]) {
            $values = @($copy.$key | Where-Object { $_ -ine $ProxyHost -and $_ -ine $domainRule -and $_ -ine ('domain:' + $ProxyHost) })
            $copy.$key = $values
        }
    }
    foreach ($key in @('ProxyIp','BlockIp')) {
        if ($copy.PSObject.Properties[$key]) {
            $values = @($copy.$key | Where-Object { $rule = $_; -not (@($Cidrs | ForEach-Object { $_; ($_ -split '/')[0] }) -contains $rule) })
            $copy.$key = $values
        }
    }
    $hosts = $copy.DnsHosts
    if ($null -eq $hosts) { $hosts = [pscustomobject]@{} }
    if ($hosts -isnot [pscustomobject]) { throw "DnsHosts должен быть JSON-объектом." }
    $ips = @($Cidrs | ForEach-Object { ($_ -split '/')[0] })
    $hostValue = if ($ips.Count -eq 1) { $ips[0] } else { $ips }
    $hosts | Add-Member NoteProperty $ProxyHost $hostValue -Force
    $copy | Add-Member NoteProperty DnsHosts $hosts -Force
    return $copy
}

function Open-HappRoutingLink {
    param([string]$Link)
    try { Set-Clipboard -Value $Link -ErrorAction Stop; Write-C "Ссылка маршрутизации скопирована. В Happ её можно импортировать из буфера." Gray } catch {}
    try { Start-Process -FilePath $Link -ErrorAction Stop | Out-Null }
    catch { Write-C "Не удалось открыть Happ автоматически. Импортируйте сохранённую ссылку из файла routing-link.txt." Yellow }
}

function Set-HappCompatibility {
    Show-Header
    Write-C "Happ TUN · исключение для прокси Pesherkino" Cyan
    Write-C "В Happ экспортируйте активный профиль маршрутизации нужной подписки." White
    Write-C "Потребуется ссылка happ://routing/add/... или JSON-файл этого профиля." Gray
    Write-C "При JSON-подписке, запрещающей импорт маршрутизации, используйте исключение по приложению ниже." Yellow
    $answer = Read-Host "Вставьте ссылку / путь к JSON-файлу; C — взять из буфера; Enter — показать исключение Discord из TUN"
    if ([string]::IsNullOrWhiteSpace($answer)) { Show-HappAppBypass; return }
    if ($answer -ieq 'C') { $answer = [string](Get-Clipboard -Raw -ErrorAction Stop) }
    $candidate = $answer.Trim().Trim('"')
    if ($candidate -notmatch '^(happ://|\{)' -and (Test-Path -LiteralPath $candidate -PathType Leaf)) {
        if ((Get-Item -LiteralPath $candidate).Length -gt 262144) { throw "JSON-файл слишком большой." }
        $answer = [IO.File]::ReadAllText($candidate)
    }
    $profile = Read-HappRoutingProfile $answer
    $cidrs = @(Get-CompatibilityProxyCidrs)
    if (-not $cidrs.Count) { return }
    $updated = Add-HappProxyRules $profile $cidrs
    $backup = New-CompatibilityBackup "Happ"
    Write-CompatibilityJson (Join-Path $backup 'before.json') $profile
    Write-CompatibilityJson (Join-Path $backup 'routing.json') $updated
    $link = ConvertTo-HappRoutingLink $updated
    [IO.File]::WriteAllText((Join-Path $backup 'routing-link.txt'),$link,(New-Object Text.UTF8Encoding($false)))
    Write-CompatibilityJson (Join-Path $backup 'manifest.json') ([ordered]@{Kind='Happ'; Name=[string]$profile.Name; Created=[DateTime]::UtcNow.ToString('o')})
    Write-C ("[OK] Профиль подготовлен: " + $profile.Name) Green
    Write-C ("Резервная копия и ссылка: " + $backup) Gray
    Open-HappRoutingLink $link
    Write-C "Завершите импорт в нужную подписку Happ, выберите этот профиль и переподключите TUN." White
    Write-C "Порядок правил сохранён. Если широкое Proxy/Block-правило перехватывает прокси, проверьте приоритет Direct в Happ." Yellow
    Write-C "IP закреплён в DnsHosts: при смене IP сервера повторите настройку." Gray
    Show-HappAppBypass
}

function Show-HappAppBypass {
    Write-C "Для голоса: Happ → настройки прокси для приложений → режим исключений (Bypass)." Cyan
    Write-C "Добавьте установленные Discord / Discord PTB / Discord Canary и переподключите TUN." White
    Write-C "В актуальном Happ используйте Xray TUN с поддержкой исключений приложений." Gray
    foreach ($dir in @(Get-ActiveDiscordDirs)) {
        foreach ($name in @('Discord.exe','DiscordPTB.exe','DiscordCanary.exe')) {
            $exe = Join-Path $dir $name
            if (Test-Path -LiteralPath $exe) { Write-C $exe Gray }
        }
    }
    Write-C "После обновления Discord проверьте путь исключения. Затем проверьте вход и голосовой канал." Gray
    Write-C "Импорт маршрутизации не меняет список приложений автоматически." Gray
}

function Get-ZapretService {
    try { return Get-CimInstance Win32_Service -Filter "Name='zapret'" -ErrorAction Stop } catch { return $null }
}

function Get-WinwsExecutable {
    param([string]$CommandLine)
    if ($CommandLine -match '^\s*"([^"]*\\winws\.exe)"(?:\s|$)') { return $Matches[1] }
    if ($CommandLine -match '^\s*([^\s"]*\\winws\.exe)(?:\s|$)') { return $Matches[1] }
    return $null
}

function Test-FlowsealFolder {
    param([string]$Path)
    return ((Test-Path -LiteralPath (Join-Path $Path 'service.bat') -PathType Leaf) -and
        (Test-Path -LiteralPath (Join-Path $Path 'bin\winws.exe') -PathType Leaf) -and
        (Test-Path -LiteralPath (Join-Path $Path 'lists') -PathType Container) -and
        @((Get-ChildItem -LiteralPath $Path -Filter 'general*.bat' -File -ErrorAction SilentlyContinue)).Count -gt 0)
}

function Get-ZapretFolders {
    $candidates = @()
    $service = Get-ZapretService
    if ($service) {
        $exe = Get-WinwsExecutable $service.PathName
        if ($exe) { $candidates += Split-Path (Split-Path $exe -Parent) -Parent }
    }
    try {
        foreach ($process in @(Get-CimInstance Win32_Process -Filter "Name='winws.exe'" -ErrorAction Stop)) {
            if ($process.ExecutablePath) { $candidates += Split-Path (Split-Path $process.ExecutablePath -Parent) -Parent }
        }
    } catch {}
    foreach ($path in @($candidates | Select-Object -Unique)) { if (Test-FlowsealFolder $path) { $path } }
}

function Select-ZapretFolder {
    $found = @(Get-ZapretFolders)
    for ($i=0; $i -lt $found.Count; $i++) { Write-C (([string]($i+1)) + ". " + $found[$i]) White }
    Write-C "Папка может находиться на любом диске. Укажите корень сборки с service.bat, bin и lists." Gray
    $answer = Read-Host "Введите путь или номер найденной папки; Enter — отмена"
    if ([string]::IsNullOrWhiteSpace($answer)) { return $null }
    $number = 0
    if ([int]::TryParse($answer,[ref]$number) -and $number -ge 1 -and $number -le $found.Count) { $answer = $found[$number-1] }
    $path = (Resolve-Path -LiteralPath $answer.Trim().Trim('"') -ErrorAction Stop).ProviderPath
    if (-not (Test-FlowsealFolder $path)) { throw "В этой папке не найдена сборка Flowseal: нужны service.bat, bin\winws.exe, lists и general*.bat." }
    # Flowseal's cmd/service parser expands these characters even inside quotes.
    if ($path -match '[%!\r\n"]') { throw "Для Flowseal нужен путь без %, ! и кавычек. Переместите папку и повторите." }
    return $path
}

function Read-ZapretBatch {
    param([string]$Path)
    $bytes = [IO.File]::ReadAllBytes($Path)
    if ($bytes.Length -gt 1048576) { throw "Слишком большой BAT: $Path" }
    $bom = $bytes.Length -ge 3 -and $bytes[0] -eq 239 -and $bytes[1] -eq 187 -and $bytes[2] -eq 191
    $encoding = New-Object Text.UTF8Encoding($bom,$true)
    try { $text = $encoding.GetString($bytes).TrimStart([char]0xFEFF) }
    catch { throw "BAT должен быть в UTF-8, как актуальная сборка Flowseal: $Path" }
    return [pscustomobject]@{Text=$text; Encoding=$encoding}
}

function Add-ZapretCompatibilityProfiles {
    param([string]$Text, [string]$IpSetPath, [switch]$Batch)
    if ($Text.Contains('pesherkino-proxy-ip.txt')) { return $Text }
    $checkPath = if ($Batch) { $IpSetPath -replace '^%LISTS%', '' } else { $IpSetPath }
    if ($checkPath -match '[%!\r\n"]') { throw "Некорректный путь списка IP." }
    # An action-free profile passes matching packets unchanged. Profiles are first-match.
    $profiles = '--filter-tcp=' + $ProxyPort + ' --ipset="' + $IpSetPath + '" --new '
    $profiles += '--filter-udp=19294-19344,50000-65535 --filter-l7=discord,stun --new '
    $searchStart = 0
    if ($Batch) {
        $launches = [regex]::Matches($Text,'(?im)^\s*start\s+[^\r\n]*"%BIN%winws\.exe"[^\r\n]*')
        if ($launches.Count -ne 1 -or $Text -notmatch '(?im)^\s*set\s+"LISTS=%~dp0lists\\"\s*$') {
            throw "Неподдерживаемый формат BAT. Ожидается актуальная стратегия Flowseal с одним запуском winws.exe."
        }
        $searchStart = $launches[0].Index + $launches[0].Length
        if (-not $launches[0].Value.TrimEnd().EndsWith('^')) { throw "Параметры winws должны продолжаться на следующей строке." }
        $newline = if ($Text.Contains("`r`n")) { "`r`n" } else { "`n" }
        $profiles = $profiles.Replace(' --new ',(' --new ^' + $newline))
    }
    $match = [regex]::Match($Text.Substring($searchStart),'--filter-(?:tcp|udp|l7|l3)=')
    if (-not $match.Success) { throw "Не найдены профили фильтрации winws." }
    $position = $searchStart + $match.Index
    if ($Batch -and $Text.Substring($searchStart,$match.Index) -notmatch '^\s*$') { throw "Неизвестные параметры перед первым профилем BAT." }
    return $Text.Insert($position,$profiles)
}

function Test-CompatibilityAdmin {
    try {
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        return (New-Object Security.Principal.WindowsPrincipal($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch { return $false }
}

function Set-ZapretServicePath {
    param([string]$PathName)
    $service = Get-ZapretService
    if (-not $service) { throw "Служба zapret больше не найдена." }
    $running = $service.State -eq 'Running'
    if ($running) { Stop-Service -Name zapret -ErrorAction Stop }
    try {
        $result = Invoke-CimMethod -InputObject $service -MethodName Change -Arguments @{PathName=$PathName} -ErrorAction Stop
        if ($result.ReturnValue -ne 0) { throw "Не удалось изменить службу zapret, код $($result.ReturnValue)." }
    }
    finally { if ($running) { Start-Service -Name zapret -ErrorAction Stop } }
}

function Restore-ZapretBackup {
    param([string]$Backup)
    $manifest = [IO.File]::ReadAllText((Join-Path $Backup 'manifest.json')) | ConvertFrom-Json
    if ($manifest.Kind -ne 'Zapret') { throw "Это не резервная копия Zapret." }
    # Preflight everything: never overwrite edits made after our configuration.
    foreach ($file in $manifest.Files) {
        if (Test-Path -LiteralPath $file.Path) {
            $hash = (Get-FileHash -LiteralPath $file.Path -Algorithm SHA256).Hash
            if ($hash -ne $file.AfterHash -and $hash -ne $file.BeforeHash) { throw "Файл изменён после настройки: $($file.Path). Сохраните свои изменения перед откатом." }
        }
        elseif ($file.BeforeExists) { throw "Исходный файл перемещён или удалён: $($file.Path)." }
        if ($file.BeforeExists -and (Get-FileHash -LiteralPath (Join-Path $Backup $file.Copy) -Algorithm SHA256).Hash -ne $file.BeforeHash) {
            throw "Резервная копия повреждена: $($file.Copy)."
        }
    }
    $service = $null
    if ($manifest.ServiceBefore) {
        $service = Get-ZapretService
        if (-not $service -or ($service.PathName -ne $manifest.ServiceAfter -and $service.PathName -ne $manifest.ServiceBefore)) { throw "Конфигурация службы zapret изменилась. Автоматический откат остановлен." }
        if (-not (Test-CompatibilityAdmin)) { throw "Для отката службы запустите PowerShell от администратора." }
    }
    foreach ($file in $manifest.Files) {
        if ($file.BeforeExists) { [IO.File]::Copy((Join-Path $Backup $file.Copy),$file.Path,$true) }
        elseif (Test-Path -LiteralPath $file.Path) { Remove-Item -LiteralPath $file.Path -ErrorAction Stop }
    }
    if ($service -and $service.PathName -ne $manifest.ServiceBefore) { Set-ZapretServicePath $manifest.ServiceBefore }
    if ($service -and $manifest.ServiceWasRunning -and (Get-ZapretService).State -ne 'Running') { Start-Service -Name zapret -ErrorAction Stop }
    $manifest | Add-Member NoteProperty Restored $true -Force
    Write-CompatibilityJson (Join-Path $Backup 'manifest.json') $manifest
}

function Set-ZapretCompatibility {
    Show-Header
    Write-C "Flowseal Zapret · совместимость с Pesherkino" Cyan
    $folder = Select-ZapretFolder
    if (-not $folder) { return }
    $service = Get-ZapretService
    $serviceExe = if ($service) { Get-WinwsExecutable $service.PathName } else { $null }
    $ownsService = $serviceExe -and $serviceExe -ieq (Join-Path $folder 'bin\winws.exe')
    if ($ownsService -and -not (Test-CompatibilityAdmin)) { throw "Для изменения установленной службы Zapret запустите PowerShell от администратора и повторите этот пункт." }
    foreach ($directory in @(Get-ChildItem -LiteralPath (Get-CompatibilityHome) -Directory)) {
        $manifestPath = Join-Path $directory.FullName 'manifest.json'
        if (Test-Path -LiteralPath $manifestPath) {
            $old = [IO.File]::ReadAllText($manifestPath) | ConvertFrom-Json
            if ($old.Kind -eq 'Zapret' -and $old.Folder -ieq $folder -and -not $old.Restored) {
                Write-C "Эта папка уже настроена. Для смены IP или обновлённой сборки сначала отмените прежние изменения." Yellow
                return
            }
        }
    }
    $cidrs = @(Get-CompatibilityProxyCidrs)
    if (-not $cidrs.Count) { return }
    $ipset = Join-Path $folder 'lists\pesherkino-proxy-ip.txt'
    $changes = @([pscustomobject]@{Path=$ipset; Text=($cidrs -join "`r`n") + "`r`n"; Encoding=(New-Object Text.UTF8Encoding($false))})
    # Prepare every strategy before changing any file, including installed-service arguments.
    foreach ($bat in @(Get-ChildItem -LiteralPath $folder -Filter 'general*.bat' -File)) {
        $source = Read-ZapretBatch $bat.FullName
        $updated = Add-ZapretCompatibilityProfiles $source.Text '%LISTS%pesherkino-proxy-ip.txt' -Batch
        if ($updated -ne $source.Text) { $changes += [pscustomobject]@{Path=$bat.FullName; Text=$updated; Encoding=$source.Encoding} }
    }
    $serviceAfter = if ($ownsService) { Add-ZapretCompatibilityProfiles $service.PathName $ipset } else { $null }
    $backup = New-CompatibilityBackup 'Zapret'
    $records = @()
    foreach ($change in $changes) {
        $exists = Test-Path -LiteralPath $change.Path -PathType Leaf
        $copy = [string]$records.Count + '.bak'
        $beforeHash = $null
        if ($exists) {
            [IO.File]::Copy($change.Path,(Join-Path $backup $copy),$false)
            $beforeHash = (Get-FileHash -LiteralPath $change.Path -Algorithm SHA256).Hash
        }
        $records += [pscustomobject]@{Path=$change.Path; Copy=$copy; BeforeExists=$exists; BeforeHash=$beforeHash; AfterHash=$beforeHash}
    }
    $manifest = [pscustomobject]@{Kind='Zapret'; Folder=$folder; Created=[DateTime]::UtcNow.ToString('o'); Files=$records;
        ServiceBefore=$(if ($ownsService) { $service.PathName } else { $null }); ServiceAfter=$serviceAfter;
        ServiceWasRunning=($ownsService -and $service.State -eq 'Running'); Restored=$false}
    $manifestPath = Join-Path $backup 'manifest.json'
    Write-CompatibilityJson $manifestPath $manifest
    try {
        for ($i=0; $i -lt $changes.Count; $i++) {
            [IO.File]::WriteAllText($changes[$i].Path,$changes[$i].Text,$changes[$i].Encoding)
            $records[$i].AfterHash = (Get-FileHash -LiteralPath $changes[$i].Path -Algorithm SHA256).Hash
            Write-CompatibilityJson $manifestPath $manifest
        }
        if ($ownsService -and $serviceAfter -ne $service.PathName) { Set-ZapretServicePath $serviceAfter }
    }
    catch {
        $failure = $_.Exception.Message
        try { Restore-ZapretBackup $backup }
        catch { Write-C ("Автоматический откат не завершён: " + $_.Exception.Message + ". Копии: " + $backup) Red }
        throw "Настройка Zapret не завершена: $failure"
    }
    Write-C ("[OK] Добавлены правила в стратегий: " + ($changes.Count-1)) Green
    Write-C "Соединение с прокси и распознанный Discord/STUN UDP проходят без дополнительной обработки Zapret." White
    Write-C ("Резервная копия: " + $backup) Gray
    if ($ownsService) { Write-C "Параметры службы обновлены; работающая служба перезапущена." Green }
    else { Write-C "Перезапустите запущенный general*.bat из этой папки, чтобы применить параметры." Yellow }
    Write-C "Проверьте вход в Discord и голос. После обновления сборки проверьте совместимость повторно." Gray
}

function Restore-Compatibility {
    $backups = @(Get-ChildItem -LiteralPath (Get-CompatibilityHome) -Directory | Where-Object {
        Test-Path -LiteralPath (Join-Path $_.FullName 'manifest.json')
    } | Sort-Object Name -Descending)
    if (-not $backups.Count) { Write-C "Резервных копий пока нет." Gray; return }
    for ($i=0; $i -lt $backups.Count; $i++) { Write-C (([string]($i+1)) + '. ' + $backups[$i].Name) White }
    $answer = Read-Host "Номер копии для отката; Enter — отмена"
    $number = 0
    if (-not [int]::TryParse($answer,[ref]$number) -or $number -lt 1 -or $number -gt $backups.Count) { return }
    $backup = $backups[$number-1].FullName
    $manifest = [IO.File]::ReadAllText((Join-Path $backup 'manifest.json')) | ConvertFrom-Json
    if ($manifest.Kind -eq 'Happ') {
        $profile = Read-HappRoutingProfile ([IO.File]::ReadAllText((Join-Path $backup 'before.json')))
        Open-HappRoutingLink (ConvertTo-HappRoutingLink $profile)
        Write-C "Импортируйте прежний профиль в ту же подписку Happ и переподключите TUN." White
        Write-C "Исключения приложений, добавленные вручную, убираются в настройках Happ." Gray
    }
    elseif ($manifest.Kind -eq 'Zapret') {
        Restore-ZapretBackup $backup
        Write-C "[OK] Файлы и параметры службы восстановлены." Green
        Write-C "Если Zapret запускался через BAT, перезапустите его для применения." Gray
    }
}

function Show-Compatibility {
    while ($true) {
        Show-Header
        Write-C "Совместимость" Cyan
        Write-C "1. Happ TUN — исключения для прокси и инструкция для голоса" White
        Write-C "2. Flowseal Zapret — настроить выбранную папку" White
        Write-C "3. Отменить изменения из резервной копии" White
        Write-C "0. Назад" Gray
        $choice = Read-Host "Выберите действие"
        if ([string]::IsNullOrWhiteSpace($choice) -or $choice -eq '0') { return }
        try {
            switch ($choice) {
                '1' { Set-HappCompatibility }
                '2' { Set-ZapretCompatibility }
                '3' { Restore-Compatibility }
                default { continue }
            }
        } catch { Show-ActionError -ErrorRecord $_ "Настройки, копии и откат доступны в разделе совместимости." }
        Read-Host "Enter для продолжения" | Out-Null
    }
}

function Show-Help {
    Show-Header
    Write-C "Помощь и поддержка" Cyan
    Write-C "1. Discord отсутствует — выберите «Установить Discord»." White
    Write-C "2. Перестал работать после обновления — «Восстановить подключение»." White
    Write-C "3. Проблемы со входом — «Проверить соединение», затем «Сохранить отчёт»." White
    Write-C "Вход выполняется в Discord: пароль и 2FA либо QR-код с телефона." Gray
    Write-C "Для Happ TUN и Zapret откройте «Совместимость с Happ / Zapret»." Yellow
    Write-C "Telegram Web: 9 включает фикс, T/10 показывает статус, D/11 отключает его." White
    Write-C "Поддержка: @pesherkino_support" Cyan
}

function Show-About {
    Show-Header
    Write-C "Pesherkino VPN · Работаем ради вас" Cyan
    Write-C "Бот: https://t.me/pesherkino_bot" White
    Write-C "Новости: https://t.me/pesherkinonews" White
    Write-C "Сайт: https://cabinet.netherus.com" White
    Write-C "Поддержка: https://t.me/pesherkino_support" White
    Write-C "Подключение Discord использует Discord Drover." Gray
    Write-C "Оригинальный проект: https://github.com/hdrover/discord-drover" Gray
    Write-C "Telegram Web Fix: https://github.com/frdlss-prog/telegram-web-fix" Gray
}

function Test-TelegramIPv4 {
    param([string]$Ip)
    if ([string]::IsNullOrWhiteSpace($Ip) -or $Ip -notmatch '^\d{1,3}(\.\d{1,3}){3}$') { return $false }
    $parsed = $null
    return [System.Net.IPAddress]::TryParse($Ip, [ref]$parsed) -and
        $parsed.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork
}

function Get-TelegramManagedDomains {
    return @(
        "web.telegram.org", "webk.telegram.org", "weba.telegram.org",
        "telegram.me", "www.telegram.me", "t.me", "www.t.me",
        "kws2.web.telegram.org", "kws2-1.web.telegram.org", "kws4.web.telegram.org", "kws4-1.web.telegram.org",
        "zws2.web.telegram.org", "zws2-1.web.telegram.org", "zws4.web.telegram.org", "zws4-1.web.telegram.org",
        "venus.web.telegram.org", "venus-1.web.telegram.org", "pluto.web.telegram.org", "aurora.web.telegram.org",
        "vesta.web.telegram.org", "vesta-1.web.telegram.org", "flora.web.telegram.org"
    )
}

function Get-TelegramHostsPath {
    $path = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
    if ([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess) {
        $path = Join-Path $env:SystemRoot 'Sysnative\drivers\etc\hosts'
    }
    return $path
}

function Get-TelegramWebState {
    $hostsPath = Get-TelegramHostsPath
    $domainPattern = (@(Get-TelegramManagedDomains | ForEach-Object { [regex]::Escape([string]$_) }) -join '|')
    $mappingPattern = '^\s*(?<ip>\d{1,3}(?:\.\d{1,3}){3}|::1)\s+(?<domain>' + $domainPattern + ')\s*$'
    $mappedIps = New-Object System.Collections.Generic.List[string]
    $hasMarker = $false
    $inBlock = $false

    if (Test-Path -LiteralPath $hostsPath -PathType Leaf) {
        try {
            foreach ($line in [IO.File]::ReadAllLines($hostsPath)) {
                if ($line.Trim() -ieq '# telegram-web-fix') {
                    $hasMarker = $true
                    $inBlock = $true
                    continue
                }
                if ($inBlock -and $line -match $mappingPattern) {
                    $mappedIp = [string]$Matches.ip
                    $mappedDomain = [string]$Matches.domain
                    if ($mappedDomain -ieq 'web.telegram.org' -and (Test-TelegramIPv4 $mappedIp) -and -not $mappedIps.Contains($mappedIp)) {
                        $mappedIps.Add($mappedIp)
                    }
                    continue
                }
                $inBlock = $false
            }
        } catch {}
    }

    $configuredIp = $null
    if (Test-Path -LiteralPath $TelegramIpFile -PathType Leaf) {
        try {
            $candidate = ([string](Get-Content -LiteralPath $TelegramIpFile -TotalCount 1 -ErrorAction Stop)).Trim()
            if (Test-TelegramIPv4 $candidate) { $configuredIp = $candidate }
        } catch {}
    }

    $backupPath = Join-Path $TelegramBackupDir 'hosts.backup'
    $lastBackupPath = Join-Path $TelegramBackupDir 'hosts-last.backup'
    return [pscustomobject]@{
        HostsPath = $hostsPath
        HasMarker = $hasMarker
        IsActive = ($hasMarker -and $mappedIps.Count -gt 0)
        MappedIps = @($mappedIps)
        ConfiguredIp = $configuredIp
        CheckIp = $(if ($mappedIps.Count -gt 0) { $mappedIps[0] } else { $configuredIp })
        BackupPath = $backupPath
        HasBackup = (Test-Path -LiteralPath $backupPath -PathType Leaf)
        LastBackupPath = $lastBackupPath
        HasLastBackup = (Test-Path -LiteralPath $lastBackupPath -PathType Leaf)
    }
}

function ConvertFrom-TelegramIPv4Number {
    param([uint64]$Value)
    return '{0}.{1}.{2}.{3}' -f [int](($Value -shr 24) -band 255), [int](($Value -shr 16) -band 255), [int](($Value -shr 8) -band 255), [int]($Value -band 255)
}

function Get-TelegramCidrSamples {
    param([string]$Cidr)
    if ($Cidr -notmatch '^(\d{1,3}(?:\.\d{1,3}){3})/(\d{1,2})$') { return @() }
    $parts = @($Matches[1].Split('.') | ForEach-Object { [int]$_ })
    if (@($parts | Where-Object { $_ -gt 255 -or $_ -lt 0 }).Count -gt 0) { return @() }
    $prefix = [int]$Matches[2]
    if ($prefix -lt 8 -or $prefix -gt 32) { return @() }

    [uint64]$address = ([uint64]$parts[0] * 16777216) + ([uint64]$parts[1] * 65536) + ([uint64]$parts[2] * 256) + [uint64]$parts[3]
    $hostBits = 32 - $prefix
    [uint64]$size = [Math]::Pow(2, $hostBits)
    [uint64]$mask = [uint64]4294967295
    if ($hostBits -gt 0) { $mask = ([uint64]([uint64]4294967295 -shl $hostBits)) -band [uint64]4294967295 }
    [uint64]$network = $address -band $mask
    [uint64]$last = $network + $size - 1
    $offsets = New-Object 'System.Collections.Generic.HashSet[System.UInt64]'

    if ($size -le 2) {
        for ([uint64]$offset = 0; $offset -lt $size; $offset++) { [void]$offsets.Add($offset) }
    }
    else {
        foreach ($fixedOffset in @(1,2,5,10,15,20,30,40,50,60,70,80,90,100,120,150,200,250,300,400,500,600,700,800,900,1000,1500,2000,2500,3000)) {
            if ([uint64]$fixedOffset -lt ($size - 1)) { [void]$offsets.Add([uint64]$fixedOffset) }
        }
        $sampleCount = [Math]::Min(40, [int]($size - 2))
        for ($sample = 0; $sample -lt $sampleCount; $sample++) {
            [uint64]$offset = 1 + [Math]::Floor((($size - 2) * $sample) / [double]$sampleCount)
            [void]$offsets.Add($offset)
        }
        [void]$offsets.Add([uint64]($size - 2))
    }

    $result = New-Object System.Collections.Generic.List[string]
    foreach ($offset in @($offsets | Sort-Object)) {
        [uint64]$value = $network + [uint64]$offset
        if ($value -ge $network -and $value -le $last) { $result.Add((ConvertFrom-TelegramIPv4Number $value)) }
    }
    return @($result)
}

function Add-TelegramCandidate {
    param(
        [System.Collections.Generic.List[string]]$List,
        [System.Collections.Generic.HashSet[string]]$Seen,
        [string]$Ip
    )
    $Ip = ([string]$Ip).Trim()
    if ((Test-TelegramIPv4 $Ip) -and $Seen.Add($Ip)) { $List.Add($Ip) }
}

function Get-TelegramCandidates {
    New-Item -ItemType Directory -Path $TelegramLocalDir -Force | Out-Null
    $candidateList = New-Object System.Collections.Generic.List[string]
    $seen = New-Object 'System.Collections.Generic.HashSet[string]'
    $cached = @()
    $cacheFresh = $false

    if (Test-Path -LiteralPath $TelegramCandidatesFile -PathType Leaf) {
        try {
            $cached = @(Get-Content -LiteralPath $TelegramCandidatesFile -ErrorAction Stop | Where-Object { Test-TelegramIPv4 ([string]$_) })
            $cacheFresh = (@($cached).Count -gt 0) -and ((Get-Item -LiteralPath $TelegramCandidatesFile).LastWriteTimeUtc -gt [DateTime]::UtcNow.AddHours(-24))
        } catch { $cached = @() }
    }

    $refreshed = $false
    $source = "кэш IP"
    if (-not $cacheFresh) {
        Write-C "Обновляю список IP Telegram (кэш старше 24 часов или отсутствует)..." Gray
        $oldTls = [Net.ServicePointManager]::SecurityProtocol
        $cidrText = $null
        $sourceUrls = @(
            "https://core.telegram.org/resources/cidr.txt",
            "https://raw.githubusercontent.com/fernvenue/telegram-cidr-list/master/CIDR.txt"
        )
        try {
            [Net.ServicePointManager]::SecurityProtocol = $oldTls -bor [Net.SecurityProtocolType]::Tls12
            foreach ($url in $sourceUrls) {
                try {
                    $response = Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 10 -Method Get -ErrorAction Stop
                    $text = [string]$response.Content
                    $rows = @($text -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '^\d{1,3}(?:\.\d{1,3}){3}/\d{1,2}$' })
                    if ($rows.Count -gt 0) { $cidrText = $text; $source = $url; break }
                } catch {}
            }
        }
        finally { [Net.ServicePointManager]::SecurityProtocol = $oldTls }

        if ($cidrText) {
            $fresh = New-Object 'System.Collections.Generic.HashSet[string]'
            foreach ($row in ($cidrText -split "`r?`n")) {
                foreach ($ip in @(Get-TelegramCidrSamples ([string]$row.Trim()))) { [void]$fresh.Add([string]$ip) }
            }
            if ($fresh.Count -gt 0) {
                $cached = @($fresh | Sort-Object)
                $header = "# Refreshed from $source at $([DateTime]::UtcNow.ToString('yyyy-MM-dd HH:mm:ss')) UTC"
                $cacheLines = @($header) + @($cached)
                [IO.File]::WriteAllLines($TelegramCandidatesFile, [string[]]$cacheLines, [System.Text.UTF8Encoding]::new($false))
                $refreshed = $true
                Write-C ("Список обновлён: {0} кандидатов." -f $cached.Count) Green
            }
        }
        if (-not $refreshed -and $cached.Count -gt 0) {
            Write-C "Список не удалось обновить; использую сохранённый кэш." Yellow
        }
        elseif (-not $refreshed) {
            Write-C "Список не удалось загрузить; проверю встроенные адреса Telegram." Yellow
        }
    }
    elseif ($cacheFresh) {
        Write-C ("Список IP актуален ({0} адресов, обновлён за последние 24 часа)." -f $cached.Count) Gray
    }

    $previousIp = $null
    if (Test-Path -LiteralPath $TelegramIpFile -PathType Leaf) {
        try { $previousIp = ([string](Get-Content -LiteralPath $TelegramIpFile -TotalCount 1)).Trim() } catch {}
    }
    Add-TelegramCandidate $candidateList $seen $previousIp

    try {
        foreach ($record in @(Resolve-DnsName -Name "web.telegram.org" -Type A -DnsOnly -ErrorAction Stop)) {
            Add-TelegramCandidate $candidateList $seen ([string]$record.IPAddress)
        }
    } catch {}

    foreach ($ip in @(
        "149.154.167.220", "149.154.167.91", "149.154.167.51", "149.154.175.100",
        "91.108.56.130", "149.154.167.99", "149.154.175.50", "149.154.175.209",
        "149.154.170.96", "149.154.167.40", "149.154.167.50", "149.154.168.98",
        "149.154.172.98", "91.108.56.100", "91.108.56.181", "185.76.151.43"
    )) { Add-TelegramCandidate $candidateList $seen $ip }
    foreach ($ip in $cached) { Add-TelegramCandidate $candidateList $seen ([string]$ip) }

    return [pscustomobject]@{ Candidates = @($candidateList); Refreshed = $refreshed; Source = $source }
}

function Find-TelegramWebIp {
    param([string[]]$Candidates)
    if (-not $Candidates -or $Candidates.Count -eq 0) { return $null }
    $parallel = [Math]::Min(24, $Candidates.Count)
    $probeScript = @'
param([string]$Ip, [int]$TcpTimeoutMs, [int]$TlsTimeoutMs)
$client = $null
$ssl = $null
try {
    $client = [System.Net.Sockets.TcpClient]::new()
    $connect = $client.BeginConnect($Ip, 443, $null, $null)
    if (-not $connect.AsyncWaitHandle.WaitOne($TcpTimeoutMs)) { return }
    $client.EndConnect($connect)
    if (-not $client.Connected) { return }
    $ssl = New-Object System.Net.Security.SslStream($client.GetStream(), $false)
    $authenticate = $ssl.BeginAuthenticateAsClient('web.telegram.org', $null, $null)
    if (-not $authenticate.AsyncWaitHandle.WaitOne($TlsTimeoutMs)) { return }
    $ssl.EndAuthenticateAsClient($authenticate)
    if ($ssl.IsAuthenticated) { $Ip }
} catch {} finally {
    try { if ($null -ne $ssl) { $ssl.Dispose() } } catch {}
    try { if ($null -ne $client) { $client.Dispose() } } catch {}
}
'@
    $pool = [RunspaceFactory]::CreateRunspacePool(1, $parallel)
    $pool.Open()
    $found = $null
    try {
        for ($offset = 0; $offset -lt $Candidates.Count -and -not $found; $offset += $parallel) {
            $batchEnd = [Math]::Min($offset + $parallel, $Candidates.Count)
            $running = New-Object System.Collections.ArrayList
            for ($i = $offset; $i -lt $batchEnd; $i++) {
                $worker = [PowerShell]::Create()
                $worker.RunspacePool = $pool
                $null = $worker.AddScript($probeScript).AddArgument([string]$Candidates[$i]).AddArgument(1200).AddArgument(3500)
                $handle = $worker.BeginInvoke()
                [void]$running.Add([pscustomobject]@{ Ip = [string]$Candidates[$i]; Worker = $worker; Handle = $handle })
            }
            while (@($running | Where-Object { -not $_.Handle.IsCompleted }).Count -gt 0) { Start-Sleep -Milliseconds 100 }
            foreach ($entry in $running) {
                try {
                    $result = @($entry.Worker.EndInvoke($entry.Handle))
                    if (-not $found -and $result.Count -gt 0 -and [string]$result[0] -eq $entry.Ip) { $found = $entry.Ip }
                } catch {} finally { $entry.Worker.Dispose() }
            }
            if (-not $found) { Write-C ("Проверено {0} из {1} IP-адресов..." -f $batchEnd, $Candidates.Count) Gray }
        }
    }
    finally { $pool.Close(); $pool.Dispose() }
    return $found
}

function Apply-TelegramWebHosts {
    param([string]$Ip)
    $domains = @(Get-TelegramManagedDomains)
    $payload = @{ Ip = $Ip; Domains = $domains; BackupDir = $TelegramBackupDir } | ConvertTo-Json -Compress
    $payloadBase64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($payload))
    $elevatedScript = @'
$ErrorActionPreference = 'Stop'
$payload = ConvertFrom-Json ([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('__TELEGRAM_PAYLOAD__')))
$hostsPath = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
if ([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess) {
    $hostsPath = Join-Path $env:SystemRoot 'Sysnative\drivers\etc\hosts'
}
$marker = '# telegram-web-fix'
$domainPattern = (@($payload.Domains | ForEach-Object { [regex]::Escape([string]$_) }) -join '|')
$ourLine = '^\s*(?:\d{1,3}(?:\.\d{1,3}){3}|::1)\s+(?:' + $domainPattern + ')\s*$'
if (-not (Test-Path -LiteralPath $hostsPath)) { [IO.File]::WriteAllText($hostsPath, '') }
New-Item -ItemType Directory -Path ([string]$payload.BackupDir) -Force | Out-Null
Copy-Item -LiteralPath $hostsPath -Destination (Join-Path ([string]$payload.BackupDir) 'hosts-last.backup') -Force
if (-not (Test-Path -LiteralPath (Join-Path ([string]$payload.BackupDir) 'hosts.backup'))) {
    Copy-Item -LiteralPath $hostsPath -Destination (Join-Path ([string]$payload.BackupDir) 'hosts.backup') -Force
}
$encoding = [Text.UTF8Encoding]::new($false, $true)
$bytes = [IO.File]::ReadAllBytes($hostsPath)
if ($bytes.Length -ge 3 -and $bytes[0] -eq 239 -and $bytes[1] -eq 187 -and $bytes[2] -eq 191) { $encoding = [Text.UTF8Encoding]::new($true) }
elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 255 -and $bytes[1] -eq 254) { $encoding = [Text.UnicodeEncoding]::new($false, $true) }
elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 254 -and $bytes[1] -eq 255) { $encoding = [Text.UnicodeEncoding]::new($true, $true) }
else {
    try { $null = $encoding.GetString($bytes) }
    catch { $encoding = [Text.Encoding]::Default }
}
$lines = New-Object System.Collections.Generic.List[string]
if ($bytes.Length -gt 0) { foreach ($line in [IO.File]::ReadAllLines($hostsPath, $encoding)) { $lines.Add([string]$line) } }
$kept = New-Object System.Collections.Generic.List[string]
$inBlock = $false
foreach ($line in $lines) {
    if ($line.Trim() -eq $marker) { $inBlock = $true; continue }
    if ($inBlock -and $line -match $ourLine) { continue }
    $inBlock = $false
    $kept.Add($line)
}
if ($kept.Count -gt 0 -and $kept[$kept.Count - 1] -ne '') { $kept.Add('') }
$kept.Add($marker)
foreach ($domain in $payload.Domains) { $kept.Add(([string]$payload.Ip) + ' ' + [string]$domain) }
foreach ($domain in $payload.Domains) { $kept.Add('::1 ' + [string]$domain) }
[IO.File]::WriteAllLines($hostsPath, $kept.ToArray(), $encoding)
try { & (Join-Path $env:SystemRoot 'System32\ipconfig.exe') /flushdns | Out-Null } catch {}
'@
    $elevatedScript = $elevatedScript.Replace('__TELEGRAM_PAYLOAD__', $payloadBase64)
    $encodedCommand = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($elevatedScript))
    $powerShellPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $process = Start-Process -FilePath $powerShellPath -ArgumentList @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-EncodedCommand', $encodedCommand) -Verb RunAs -WindowStyle Hidden -Wait -PassThru
    if ($process.ExitCode -ne 0) { throw "Запись hosts завершилась с кодом $($process.ExitCode)." }
}

function Remove-TelegramWebHosts {
    $domains = @(Get-TelegramManagedDomains)
    $payload = @{ Domains = $domains; BackupDir = $TelegramBackupDir } | ConvertTo-Json -Compress
    $payloadBase64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($payload))
    $elevatedScript = @'
$ErrorActionPreference = 'Stop'
try {
    $payload = ConvertFrom-Json ([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('__TELEGRAM_PAYLOAD__')))
    $hostsPath = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
    if ([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess) {
        $hostsPath = Join-Path $env:SystemRoot 'Sysnative\drivers\etc\hosts'
    }
    if (-not (Test-Path -LiteralPath $hostsPath -PathType Leaf)) { throw 'Файл hosts не найден.' }

    $marker = '# telegram-web-fix'
    $domainPattern = (@($payload.Domains | ForEach-Object { [regex]::Escape([string]$_) }) -join '|')
    $managedLine = '^\s*(?:\d{1,3}(?:\.\d{1,3}){3}|::1)\s+(?:' + $domainPattern + ')\s*$'
    $bytes = [IO.File]::ReadAllBytes($hostsPath)
    $encoding = [Text.UTF8Encoding]::new($false, $true)
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 239 -and $bytes[1] -eq 187 -and $bytes[2] -eq 191) { $encoding = [Text.UTF8Encoding]::new($true) }
    elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 255 -and $bytes[1] -eq 254) { $encoding = [Text.UnicodeEncoding]::new($false, $true) }
    elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 254 -and $bytes[1] -eq 255) { $encoding = [Text.UnicodeEncoding]::new($true, $true) }
    else {
        try { $null = $encoding.GetString($bytes) }
        catch { $encoding = [Text.Encoding]::Default }
    }

    $lines = New-Object System.Collections.Generic.List[string]
    if ($bytes.Length -gt 0) { foreach ($line in [IO.File]::ReadAllLines($hostsPath, $encoding)) { $lines.Add([string]$line) } }
    $kept = New-Object System.Collections.Generic.List[string]
    $inBlock = $false
    $removed = 0
    foreach ($line in $lines) {
        if ($line.Trim() -ieq $marker) { $inBlock = $true; $removed++; continue }
        if ($inBlock -and $line -match $managedLine) { $removed++; continue }
        $inBlock = $false
        $kept.Add($line)
    }

    if ($removed -gt 0) {
        New-Item -ItemType Directory -Path ([string]$payload.BackupDir) -Force | Out-Null
        Copy-Item -LiteralPath $hostsPath -Destination (Join-Path ([string]$payload.BackupDir) 'hosts-last.backup') -Force
        [IO.File]::WriteAllLines($hostsPath, $kept.ToArray(), $encoding)
        try { & (Join-Path $env:SystemRoot 'System32\ipconfig.exe') /flushdns | Out-Null } catch {}
    }
    exit 0
}
catch { exit 1 }
'@
    $elevatedScript = $elevatedScript.Replace('__TELEGRAM_PAYLOAD__', $payloadBase64)
    $encodedCommand = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($elevatedScript))
    $powerShellPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $process = Start-Process -FilePath $powerShellPath -ArgumentList @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-EncodedCommand', $encodedCommand) -Verb RunAs -WindowStyle Hidden -Wait -PassThru
    if ($process.ExitCode -ne 0) { throw "Отключение Telegram Web Fix завершилось с кодом $($process.ExitCode)." }
}

function Show-TelegramWebStatus {
    Show-Header
    Write-C "Telegram Web · состояние фикса" Cyan
    try {
        $state = Get-TelegramWebState
        if ($state.IsActive) {
            Write-C ("Статус: активен · hosts направляет web.telegram.org на " + ($state.MappedIps -join ', ')) Green
        }
        elseif ($state.HasMarker) {
            Write-C "Статус: блок фикса найден, но запись web.telegram.org отсутствует или повреждена." Yellow
        }
        else {
            Write-C "Статус: отключён · помеченный блок в hosts не найден." Gray
        }

        if ($state.ConfiguredIp) { Write-C ("Последний сохранённый IP: " + $state.ConfiguredIp) Gray }
        if ($state.CheckIp) {
            $checkSource = if ($state.MappedIps.Count -gt 0) { "из hosts" } else { "из локального файла настроек" }
            Write-C ("Проверяю TCP :443 и TLS для " + $state.CheckIp + " (" + $checkSource + ")...") Gray
            $verifiedIp = Find-TelegramWebIp -Candidates @([string]$state.CheckIp)
            if ($verifiedIp) { Write-C "Проверка пройдена: TCP :443 и TLS доступны." Green }
            else { Write-C "Проверка не пройдена: IP сейчас не отвечает на TCP :443 или TLS." Red }
        }
        else { Write-C "Проверка IP пропущена: адрес фикса ещё не сохранён." Gray }

        if ($state.HasBackup) { Write-C ("Исходная резервная копия hosts: " + $state.BackupPath) Gray }
        else { Write-C ("Исходная резервная копия пока не создана: " + $state.BackupPath) Gray }
        if ($state.HasLastBackup) { Write-C ("Копия hosts перед последним изменением: " + $state.LastBackupPath) Gray }
    }
    catch { Show-ActionError -ErrorRecord $_ "Повторите проверку. Если ошибка сохранится, сохраните диагностический отчёт." }
}

function Disable-TelegramWebFix {
    Show-Header
    Write-C "Telegram Web · отключение фикса" Cyan
    try {
        $state = Get-TelegramWebState
        if (-not $state.HasMarker) {
            Write-C "Помеченный блок не найден; файл hosts не изменён." Gray
            if ($state.HasBackup) { Write-C ("Резервная копия hosts: " + $state.BackupPath) Gray }
            else { Write-C ("Резервная копия не найдена: " + $state.BackupPath) Gray }
            return
        }

        Write-C "Удаляю только записи внутри блока # telegram-web-fix. Остальные строки hosts сохранятся." Gray
        if (-not (Test-CompatibilityAdmin)) { Write-C "Windows запросит подтверждение администратора для изменения hosts." Yellow }
        Remove-TelegramWebHosts
        $after = Get-TelegramWebState
        if ($after.HasMarker) { throw "Помеченный блок остался в hosts. Проверьте права доступа к файлу: $($after.HostsPath)" }
        Write-C "[OK] Telegram Web Fix отключён, DNS-кэш сброшен." Green
        Write-C ("Исходная резервная копия hosts: " + $after.BackupPath) Gray
        Write-C ("Копия hosts перед отключением: " + $after.LastBackupPath) Gray
    }
    catch {
        $message = [string]$_.Exception.Message
        if ($message -match '(?i)user.?canceled|cancelled|отмен') {
            Write-C "Запрос прав администратора отменён. Hosts не изменён." Yellow
        }
        else { Show-ActionError -Message $message -ErrorRecord $_ "Повторите действие и подтвердите запрос UAC. Файл hosts сохраняется в резервную копию перед изменением." }
    }
}

function Set-TelegramWebFix {
    Show-Header
    Write-C "Telegram Web · автоматическая настройка" Cyan
    try {
        $state = Get-TelegramCandidates
        if (-not $state.Candidates -or $state.Candidates.Count -eq 0) { throw "Не удалось получить список адресов Telegram." }
        Write-C "Ищу IP, где проходит TCP :443 и проверка TLS web.telegram.org..." Gray
        $ip = Find-TelegramWebIp -Candidates $state.Candidates
        if (-not $ip) { throw "Рабочий IP не найден. Файл hosts не изменён; попробуйте позже или подключитесь к другой сети." }
        New-Item -ItemType Directory -Path $TelegramLocalDir -Force | Out-Null
        [IO.File]::WriteAllText($TelegramIpFile, $ip + "`r`n", [System.Text.UTF8Encoding]::new($false))
        Write-C ("Нашёл рабочий IP: " + $ip) Green
        if (-not (Test-CompatibilityAdmin)) { Write-C "Windows запросит подтверждение администратора для записи hosts." Yellow }
        Apply-TelegramWebHosts -Ip $ip
        Write-C "[OK] Telegram Web Fix включён. Hosts сохранён с резервной копией." Green
        Write-C "Как пользоваться:" Cyan
        Write-C "1. Откройте https://web.telegram.org/k/ или https://web.telegram.org/a/." White
        Write-C "2. Войдите по QR-коду или номеру телефона; для обновления страницы нажмите Ctrl+F5." White
        Write-C "3. Чтобы обновить IP, снова выберите «Починить Telegram Web» в меню." Gray
        Write-C ("Резервная копия исходного hosts: %LOCALAPPDATA%\Pesherkino\TelegramWebFix\backup\hosts.backup") Gray
    }
    catch {
        $message = [string]$_.Exception.Message
        if ($message -match '(?i)user.?canceled|cancelled|отмен') {
            Write-C "Запрос прав администратора отменён. Hosts не изменён." Yellow
        }
        else {
            Show-ActionError -Message $message -ErrorRecord $_ -Advice "Если Windows не дала разрешение на запись hosts, повторите действие и подтвердите запрос UAC."
        }
    }
}

function Split-TuiText {
    param([string]$Text, [int]$Width)
    $Text = $Text -replace '[\r\n\t]', ' '
    $Width = [Math]::Max(1,$Width)
    while ($Text.Length -gt $Width) {
        $break = $Text.LastIndexOf(' ', $Width - 1, $Width)
        if ($break -le 0) { $break = $Width }
        $Text.Substring(0,$break)
        $Text = $Text.Substring($break).TrimStart()
    }
    $Text
}

function Write-TuiLine {
    param([string]$Text = "", [ConsoleColor]$Color = [ConsoleColor]::Gray, [int]$Width = 64)
    foreach ($line in @(Split-TuiText -Text $Text -Width $Width)) {
        Write-Host "│ " -NoNewline -ForegroundColor DarkGray
        if ($Color -eq $script:Accent) { Write-Accent $line.PadRight($Width) -NoNewline }
        else { Write-Host $line.PadRight($Width) -NoNewline -ForegroundColor $Color }
        Write-Host " │" -ForegroundColor DarkGray
    }
}

function Write-TuiStatus {
    param([string]$Name, [string]$Value, [ConsoleColor]$ValueColor, [int]$Width = 64)
    Write-TuiLine -Text (("  " + $Name + ": ").PadRight(16) + $Value) -Color $ValueColor -Width $Width
}

function Get-MenuItems {
    param([object]$Snapshot)
    return @(
        [pscustomobject]@{ Key = "1"; Label = $Snapshot.PrimaryLabel; Hint = $Snapshot.PrimaryHint; Action = $Snapshot.PrimaryAction },
        [pscustomobject]@{ Key = "2"; Label = "Восстановить подключение"; Hint = "Если Discord перестал работать"; Action = "Repair" },
        [pscustomobject]@{ Key = "3"; Label = "Проверить соединение"; Hint = "Прокси, API и сервер загрузки"; Action = "Status" },
        [pscustomobject]@{ Key = "4"; Label = "Выгрузить логи для поддержки"; Hint = "Создать архив и получить ссылку"; Action = "Report" },
        [pscustomobject]@{ Key = "P"; FallbackKey = "12"; Label = "Выбрать прокси-сервер"; Hint = "Проверить серверы и выбрать вручную"; Action = "ProxySelect" },
        [pscustomobject]@{ Key = "E"; FallbackKey = "13"; Label = "Выбрать ядро Discord Fix"; Hint = "Drover / Droute"; Action = "EngineSelect" },
        [pscustomobject]@{ Key = "C"; FallbackKey = "14"; Label = "Проверить установленное ядро"; Hint = "Определить по файлам и исправить header"; Action = "EngineCheck" },
        [pscustomobject]@{ Key = "5"; Label = "Помощь и поддержка"; Hint = ""; Action = "Help" },
        [pscustomobject]@{ Key = "6"; Label = "О Pesherkino"; Hint = ""; Action = "About" },
        [pscustomobject]@{ Key = "7"; Label = "Удалить подключение"; Hint = "Сам Discord останется"; Action = "Uninstall" },
        [pscustomobject]@{ Key = "8"; Label = "Совместимость с Happ / Zapret"; Hint = "Исключения, резервные копии и откат"; Action = "Compatibility" },
        [pscustomobject]@{ Key = "9"; Label = "Починить Telegram Web"; Hint = "Подобрать рабочий IP и обновить hosts"; Action = "TelegramFix" },
        [pscustomobject]@{ Key = "T"; FallbackKey = "10"; Label = "Статус Telegram Web"; Hint = "Проверить запись hosts и доступность IP"; Action = "TelegramStatus" },
        [pscustomobject]@{ Key = "D"; FallbackKey = "11"; Label = "Отключить Telegram Web Fix"; Hint = "Удалить только свой блок из hosts"; Action = "TelegramDisable" },
        [pscustomobject]@{ Key = "0"; Label = "Выход"; Hint = ""; Action = "Exit" }
    )
}

function Write-TuiSeparator {
    param([int]$Width = 64)
    Write-Host ("├" + ("─" * ($Width + 2)) + "┤") -ForegroundColor DarkGray
}

function Write-TuiOption {
    param([object]$Item, [bool]$Selected, [int]$Width = 64)
    $marker = if ($Selected) { "›" } else { " " }
    $prefix = " $marker [$($Item.Key)] "
    $first = $true
    foreach ($line in @(Split-TuiText $Item.Label ($Width - $prefix.Length))) {
        $text = if ($first) { $prefix + $line } else { (" " * $prefix.Length) + $line }
        $first = $false
        Write-Host "│ " -NoNewline -ForegroundColor DarkGray
        if ($Selected) {
            if ($script:UseAnsi) {
                $esc = [char]27
                Write-Host ("${esc}[48;2;52;39;25m${esc}[38;2;255;171;88m" + $text.PadRight($Width) + "${esc}[0m") -NoNewline
            }
            else { Write-Host $text.PadRight($Width) -NoNewline -ForegroundColor Yellow -BackgroundColor DarkGray }
        }
        else { Write-Host $text.PadRight($Width) -NoNewline -ForegroundColor Gray }
        Write-Host " │" -ForegroundColor DarkGray
    }
    if ($Item.Hint) { Write-TuiLine -Text ((" " * $prefix.Length) + $Item.Hint) -Width $Width -Color DarkGray }
}

function Write-PromoBlock {
    param([switch]$Framed, [int]$Width = 64)
    $title = " PESHERKINO VPN · Работаем ради вас"
    $offer = " Подключиться: https://t.me/pesherkino_bot"
    $support = " Поддержка: @pesherkino_support"
    if ($Framed) {
        Write-Accent ("├" + ("─" * ($Width + 2)) + "┤")
        Write-TuiLine $title $script:Accent $Width
        Write-TuiLine $offer White $Width
        Write-TuiLine $support Gray $Width
    }
    else {
        Write-Accent ("─" * (Get-TuiWidth))
        Write-Accent $title.Trim()
        Write-Host $offer.Trim() -ForegroundColor White
        Write-Host $support.Trim() -ForegroundColor Gray
        Write-Accent ("─" * (Get-TuiWidth))
    }
}

function Draw-MainMenu {
    param([int]$Selected, [object]$Snapshot)
    Clear-Host
    $w = Get-TuiWidth
    $items = @(Get-MenuItems $Snapshot)
    # Fit a standard 80x24 terminal; detailed hints remain in Help.
    try {
        if ([Console]::WindowHeight -gt 0 -and [Console]::WindowHeight -lt 32) {
            for ($i = 0; $i -lt $items.Count; $i++) { $items[$i].Hint = "" }
        }
    } catch {}
    Write-Host ("╭" + ("─" * ($w + 2)) + "╮") -ForegroundColor DarkGray
    Write-TuiLine " PESHERKINO FIX" $script:Accent $w
    Write-Host ("├" + ("─" * ($w + 2)) + "┤") -ForegroundColor DarkGray
    Write-TuiStatus "Прокси" $Snapshot.ProxyState $Snapshot.ProxyColor $w
    Write-TuiStatus "Discord" $Snapshot.DiscordState $Snapshot.DiscordColor $w
    Write-TuiStatus "Telegram Web Fix" $Snapshot.TelegramWebState $Snapshot.TelegramWebColor $w
    Write-TuiStatus "Подключение" $Snapshot.DroverState $Snapshot.DroverColor $w
    Write-TuiStatus "Windows" $Snapshot.SystemState $Snapshot.SystemColor $w
    Write-TuiStatus "Сеть / DNS" $Snapshot.NetworkState $Snapshot.NetworkColor $w
    Write-Host ("├" + ("─" * ($w + 2)) + "┤") -ForegroundColor DarkGray
    $rows = @()
    for ($i = 0; $i -lt $items.Count; $i++) {
        if ($items[$i].Key -in @("5","7","9","0")) { Write-TuiSeparator $w }
        $top = $null
        try { $top = [Console]::CursorTop } catch {}
        $rows += $top
        Write-TuiOption $items[$i] ($i -eq $Selected) $w
    }
    Write-Host ("├" + ("─" * ($w + 2)) + "┤") -ForegroundColor DarkGray
    Write-TuiLine " ↑ ↓ / W S · Enter · Esc · R обновить · выбор цифрой, T или D" DarkGray $w
    Write-PromoBlock -Framed -Width $w
    Write-Host ("╰" + ("─" * ($w + 2)) + "╯") -ForegroundColor DarkGray
    $end = $null
    try { $end = [Console]::CursorTop } catch {}
    $script:MenuLayout = [pscustomobject]@{ Rows = $rows; End = $end; Width = $w; Items = $items }
}

function Update-MenuSelection {
    param([int]$Previous, [int]$Selected)
    try {
        $layout = $script:MenuLayout
        if (-not $layout -or $null -eq $layout.End -or $layout.Width -ne (Get-TuiWidth)) { return $false }
        foreach ($index in @($Previous,$Selected)) {
            if ($null -eq $layout.Rows[$index]) { return $false }
            [Console]::SetCursorPosition(0,$layout.Rows[$index])
            Write-TuiOption $layout.Items[$index] ($index -eq $Selected) $layout.Width
        }
        [Console]::SetCursorPosition(0,$layout.End)
        return $true
    }
    catch { return $false }
}

function Wait-TuiKey {
    Write-Host ""
    Write-Host "Нажмите любую клавишу, чтобы вернуться в меню..." -ForegroundColor Gray
    try { [void][Console]::ReadKey($true) } catch { Read-Host "Enter для продолжения" | Out-Null }
}

function Invoke-MenuAction {
    param([string]$Action)
    $script:AutoUploadAttempted = $false
    switch ($Action) {
        "InstallDiscord" { Install-DiscordAndDrover }
        "Install" { Deploy-Drover -Mode Install | Out-Null }
        "Repair" { Deploy-Drover -Mode Repair | Out-Null }
        "Launch" { Show-Header; Start-DiscordForLogin }
        "Status" { Show-Status }
        "Report" { Show-Header; Send-DiagnosticReport -Reason "Ручная выгрузка из меню" | Out-Null }
        "Help" { Show-Help }
        "About" { Show-About }
        "Compatibility" { Show-Compatibility }
        "Happ" { Set-HappCompatibility }
        "Zapret" { Set-ZapretCompatibility }
        "TelegramFix" { Set-TelegramWebFix }
        "TelegramStatus" { Show-TelegramWebStatus }
        "TelegramDisable" { Disable-TelegramWebFix }
        "ProxySelect" { Select-ProxyServer }
        "EngineSelect" { Select-DiscordEngine }
        "EngineCheck" { Test-InstalledDiscordEngine }
        "Uninstall" { Uninstall-PesherkinoDiscord }
    }
}

function Show-FallbackMenu {
    while ($true) {
        Show-Header
        $snapshot = Get-MenuSnapshot
        Write-C ("Прокси: " + $snapshot.ProxyState) $snapshot.ProxyColor
        Write-C ("Discord: " + $snapshot.DiscordState + "; Telegram Web Fix: " + $snapshot.TelegramWebState + "; подключение: " + $snapshot.DroverState) White
        Write-C ("Windows: " + $snapshot.SystemState + "; сеть/DNS: " + $snapshot.NetworkState) $snapshot.NetworkColor
        $items = @(Get-MenuItems $snapshot)
        foreach ($item in $items) {
            if ($item.Key -in @("5","7","9","0")) { Write-C ("─" * (Get-TuiWidth)) DarkGray }
            $displayKey = if ($item.FallbackKey) { $item.FallbackKey } else { $item.Key }
            Write-C ($displayKey + ". " + $item.Label) White
        }
        Write-C "R. Обновить состояние" Gray
        Write-PromoBlock
        $choice = Read-Host "Выберите действие"
        # Read-Host returns an empty value at EOF when stdin is redirected.
        if ($null -eq $choice -or ([Console]::IsInputRedirected -and [string]::IsNullOrEmpty($choice))) { return }
        if ($choice -ieq "r") { $null = Get-MenuSnapshot -RefreshNetwork; continue }
        $item = $items | Where-Object { $_.Key -eq $choice -or $_.FallbackKey -eq $choice } | Select-Object -First 1
        if (-not $item) { continue }
        if ($item.Action -eq "Exit") { return }
        try { Invoke-MenuAction $item.Action } catch { Show-ActionError -ErrorRecord $_ }
        Read-Host "Enter для продолжения" | Out-Null
    }
}

function Show-Menu {
    $selected = 0
    try {
        $null = [Console]::KeyAvailable
        if ([Console]::IsInputRedirected -or [Console]::WindowWidth -lt 70 -or [Console]::WindowHeight -lt 29) { throw "Use text menu" }
    }
    catch { Show-FallbackMenu; return }
    $cursorVisible = $true
    try { $cursorVisible = [Console]::CursorVisible; [Console]::CursorVisible = $false } catch {}
    try {
        Show-Header
        Write-Host "Проверяю подключение..." -ForegroundColor Gray
        $snapshot = Get-MenuSnapshot
        Draw-MainMenu $selected $snapshot
        while ($true) {
            try { $key = [Console]::ReadKey($true) } catch { Show-FallbackMenu; return }
            $items = @(Get-MenuItems $snapshot)
            $previous = $selected
            $execute = $false
            switch ([string]$key.Key) {
                "UpArrow" { $selected = ($selected + $items.Count - 1) % $items.Count }
                "W" { $selected = ($selected + $items.Count - 1) % $items.Count }
                "DownArrow" { $selected = ($selected + 1) % $items.Count }
                "S" { $selected = ($selected + 1) % $items.Count }
                "Escape" { return }
                "R" { $snapshot = Get-MenuSnapshot -RefreshNetwork; Draw-MainMenu $selected $snapshot }
                "Enter" { $execute = $true }
                default {
                    for ($i = 0; $i -lt $items.Count; $i++) {
                        if (([string]$key.Key -ieq $items[$i].Key) -or ([string]$key.KeyChar -ieq $items[$i].Key)) { $selected = $i; $execute = $true; break }
                    }
                }
            }
            if ($execute) {
                if ($items[$selected].Action -eq "Exit") { return }
                try { [Console]::CursorVisible = $true } catch {}
                try { Invoke-MenuAction $items[$selected].Action } catch { Show-ActionError -ErrorRecord $_ }
                Wait-TuiKey
                try { [Console]::CursorVisible = $false } catch {}
                $snapshot = Get-MenuSnapshot
                Draw-MainMenu $selected $snapshot
            }
            elseif ($previous -ne $selected) {
                if (-not (Update-MenuSelection $previous $selected)) { Draw-MainMenu $selected $snapshot }
            }
        }
    }
    finally { try { [Console]::CursorVisible = $cursorVisible } catch {} }
}

try {
    $script:AutoUploadAttempted = $false
    if ($Action -eq "Menu") {
        Test-InstalledDiscordEngine -Startup
    }
    switch ($Action) {
        "Install" { Deploy-Drover -Mode Install | Out-Null }
        "InstallDiscord" { Install-DiscordAndDrover }
        "Repair" { Deploy-Drover -Mode Repair | Out-Null }
        "Uninstall" { Uninstall-PesherkinoDiscord }
        "Status" { Show-Status }
        "Report" { Send-DiagnosticReport -Reason "Ручная выгрузка из команды" | Out-Null }
        "Help" { Show-Help }
        "About" { Show-About }
        "Compatibility" { Show-Compatibility }
        "Happ" { Set-HappCompatibility }
        "Zapret" { Set-ZapretCompatibility }
        "TelegramFix" { Set-TelegramWebFix }
        "TelegramStatus" { Show-TelegramWebStatus }
        "TelegramDisable" { Disable-TelegramWebFix }
        "ProxySelect" { Select-ProxyServer }
        "EngineSelect" { Select-DiscordEngine }
        "EngineCheck" { Test-InstalledDiscordEngine }
        default { Show-Menu }
    }
}
catch {
    Show-ActionError -ErrorRecord $_ -Advice "Произошла непредвиденная ошибка. Подробный стек вызовов включён в архив диагностики."
}
finally {
    try {
        if ($null -ne $script:OriginalBackground) { $Host.UI.RawUI.BackgroundColor = $script:OriginalBackground }
        if ($null -ne $script:OriginalForeground) { $Host.UI.RawUI.ForegroundColor = $script:OriginalForeground }
    } catch {}
}
