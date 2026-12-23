# Записує адресу сервера (playit.gg) й оголошення в server.json на GitHub. Лаунчери гравців прочитають їх самі.
param([string]$Address, [string]$Message)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$repository = 'wxsdr/kurahivka-game'
if (-not $PSBoundParameters.ContainsKey('Address')) { $Address = Read-Host 'Адреса з playit.gg, наприклад назва.gl.at.ply.gg:12345 (порожньо — сервера немає)' }
if (-not $PSBoundParameters.ContainsKey('Message')) { $Message = Read-Host 'Оголошення для гравців (можна порожнє)' }
$Address = $Address.Trim()
if ($Address -and $Address -notmatch '^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?(:\d{1,5})?$') { throw 'Адреса має виглядати як назва.gl.at.ply.gg:12345, без https:// і пробілів' }

$gh = Get-Command gh -ErrorAction SilentlyContinue
if ($gh) { cmd /c 'gh auth status --hostname github.com >nul 2>nul'; if ($LASTEXITCODE) { $gh = $null } }
$json = [ordered]@{ address = $Address; message = [ordered]@{ uk = $Message; en = '' } } | ConvertTo-Json
if (-not $gh) {
    Set-Clipboard $json
    Write-Host 'Програми gh немає або в неї не ввійдено. Новий текст уже скопійовано.' -ForegroundColor Yellow
    Write-Host 'На сторінці, що відкриється, виділіть усе (Ctrl+A), вставте (Ctrl+V) і натисніть Commit changes.' -ForegroundColor Yellow
    Start-Process "https://github.com/$repository/edit/main/server.json"
    return
}

$body = [IO.Path]::GetTempFileName()
try {
    $request = @{ message = 'server.json'; content = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($json)); branch = 'main' }
    $sha = gh api "repos/$repository/contents/server.json" --jq .sha
    if ($LASTEXITCODE) { throw 'GitHub не відповів. Перевірте інтернет і доступ до репозиторію.' }
    $request.sha = $sha
    [IO.File]::WriteAllText($body, ($request | ConvertTo-Json), (New-Object Text.UTF8Encoding $false))
    $null = gh api --method PUT "repos/$repository/contents/server.json" --input $body
    if ($LASTEXITCODE) { throw 'GitHub не прийняв зміну. Перевірте, чи має ваш акаунт доступ до репозиторію.' }
}
finally { Remove-Item $body -Force }
Write-Host 'Готово! Лаунчери побачать зміну протягом 5 хвилин.' -ForegroundColor Green
