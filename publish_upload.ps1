# Працює на GitHub (.github/workflows/game-update.yml): складає файли, надіслані із сайту-адмінки, і викладає гру через publish_game.ps1.
param([string]$Id)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
if ($Id -notmatch '^\d{13}-[a-z0-9]{6}$') { throw 'Неправильний номер завантаження' }
$branch = "upload-$Id"
$repository = 'wxsdr/kurahivka-game'
$utf8 = New-Object Text.UTF8Encoding $false
$upload = Join-Path $env:RUNNER_TEMP 'upload'
$drop = Join-Path $env:RUNNER_TEMP 'drop'

function Join-Parts($file, [string]$target) {
    $source = "$target.sent"
    $output = [IO.File]::Create($source)
    try {
        for ($i = 0; $i -lt $file.parts; $i++) {
            $part = [IO.File]::OpenRead((Join-Path $upload ('{0}.{1:d3}' -f $file.name, $i)))
            try { $part.CopyTo($output) } finally { $part.Dispose() }
        }
    }
    finally { $output.Dispose() }
    if ((Get-FileHash $source -Algorithm SHA256).Hash -ne $file.sha256) { throw 'Файли пошкодилися дорогою. Спробуйте ще раз.' }
    if (-not $file.gzip) { [IO.File]::Move($source, $target); return }
    $in = [IO.File]::OpenRead($source); $gzip = New-Object IO.Compression.GZipStream $in, ([IO.Compression.CompressionMode]::Decompress); $out = [IO.File]::Create($target)
    try { $gzip.CopyTo($out) } finally { $out.Dispose(); $gzip.Dispose(); $in.Dispose() }
    [IO.File]::Delete($source)
}

$problem = ''
try {
    cmd /c "git -c core.autocrlf=false fetch --depth 1 origin $branch 2>&1"
    if ($LASTEXITCODE) { throw 'Надіслані файли не знайдено.' }
    cmd /c "git -c core.autocrlf=false worktree add `"$upload`" FETCH_HEAD 2>&1"
    if ($LASTEXITCODE) { throw 'Надіслані файли не читаються.' }
    $manifest = Get-Content (Join-Path $upload 'manifest.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($manifest.version -notmatch '^\d{1,5}\.\d{1,5}(\.\d{1,5})?$') { throw 'Версія має бути числами через крапку, наприклад 17.51' }
    New-Item -ItemType Directory $drop | Out-Null
    foreach ($file in $manifest.files) {
        if ($file.name -notin 'game.zip', 'game.exe', 'game.pck') { throw 'Незнайомий файл у завантаженні.' }
        Join-Parts $file (Join-Path $drop $file.name)
    }

    $source = $drop
    if (Test-Path "$drop\game.zip") { $source = "$drop\game.zip" }
    elseif (-not (Test-Path "$drop\game.exe")) {
        # Надіслали лише .pck: рушій той самий, що й у поточній версії.
        $previous = Join-Path $env:RUNNER_TEMP 'previous'
        cmd /c "gh release download --repo $repository --pattern KurahivkaGame.zip --dir `"$previous`" 2>&1"
        if ($LASTEXITCODE) { throw 'Не вдалося взяти рушій із попередньої версії. Додайте файл .exe.' }
        Expand-Archive "$previous\KurahivkaGame.zip" "$previous\game"
        Copy-Item "$previous\game\KurahivkaRP.exe" "$drop\game.exe"
    }

    $notes = [string]$manifest.notes
    if (-not $notes.Trim()) { $notes = "Версія $($manifest.version)" }
    $options = @{ Drop = $source; Version = $manifest.version; Notes = $notes }
    if ($manifest.test) { $options.BuildOnly = $true; $options.Output = Join-Path $env:RUNNER_TEMP 'built' }
    $log = @(& (Join-Path $PSScriptRoot 'publish_game.ps1') @options 6>&1 | ForEach-Object { "$_" })
    $failed = $LASTEXITCODE
    $log | Write-Host
    $reason = $log | Where-Object { $_ -match 'Не викладено:' } | Select-Object -Last 1
    if ($reason) { throw ($reason.Trim() -replace '^Не викладено:\s*', '') }
    if (-not $manifest.test) {
        $null = cmd /c "gh release view v$($manifest.version) --repo $repository --json tagName 2>&1"
        if ($LASTEXITCODE) { throw "GitHub не створив випуск (код $failed)." }
    }
    else {
        # Перевірка без гравців: чернетку випуску видно лише власникові, і вона одразу зникає.
        cmd /c "gh release create test-$Id `"$($options.Output)\KurahivkaGame.zip`" --repo $repository --draft --title test --notes test 2>&1"
        if ($LASTEXITCODE) { throw 'Немає права створювати випуски.' }
        cmd /c "gh release delete test-$Id --repo $repository --yes 2>&1"
    }
}
catch { $problem = "$($_.Exception.Message)" }

if ($problem) {
    Write-Host "Не викладено: $problem"
    if (Test-Path $upload) {
        # Сайт прочитає пояснення і сам прибере гілку.
        [IO.File]::WriteAllText((Join-Path $upload 'result.json'), (@{ error = $problem } | ConvertTo-Json), $utf8)
        cmd /c "git -C `"$upload`" add result.json 2>&1"
        cmd /c "git -C `"$upload`" -c user.name=admin-site -c user.email=admin-site@users.noreply.github.com commit -m result 2>&1"
        cmd /c "git -C `"$upload`" push origin HEAD:refs/heads/$branch 2>&1"
    }
    exit 1
}
cmd /c "git push origin --delete $branch 2>&1"
exit 0
