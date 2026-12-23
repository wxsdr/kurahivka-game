# Збирає гру з проєкту Godot і викладає її на GitHub. Лаунчери гравців самі побачать нову версію.
# Перетягніть на publish-game.bat папку проєкту або вже зібрану гру (папку, .exe, .pck чи .zip). Подвійний клік бере проєкт із минулого разу.
# Для перевірки без викладання: -BuildOnly.
param([string]$Drop, [string]$Project, [string]$Godot, [string]$Engine, [string]$Version, [string]$Notes, [string]$Output, [switch]$BuildOnly)
$ErrorActionPreference = 'Stop'
# Розробник бачить лише пояснення, без технічного тексту.
trap { Write-Host "`nНе викладено: $_" -ForegroundColor Red; exit 1 }
[Console]::OutputEncoding = [Text.Encoding]::UTF8
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$repository = 'wxsdr/kurahivka-game'
$name = 'KurahivkaRP'
$asset = 'KurahivkaGame.zip'
$settingsFile = Join-Path $PSScriptRoot 'my-paths.json'
$utf8 = New-Object Text.UTF8Encoding $false

function Select-Path([string]$title, [bool]$folder) {
    Add-Type -AssemblyName System.Windows.Forms
    Write-Host $title -ForegroundColor Yellow
    if ($folder) { $dialog = New-Object Windows.Forms.FolderBrowserDialog; $dialog.Description = $title }
    else { $dialog = New-Object Windows.Forms.OpenFileDialog; $dialog.Title = $title; $dialog.Filter = 'Godot (*.exe)|*.exe' }
    if ($dialog.ShowDialog() -ne 'OK') { throw 'Скасовано' }
    if ($folder) { $dialog.SelectedPath } else { $dialog.FileName }
}

function Start-Godot([string[]]$arguments, [string]$log) {
    $process = Start-Process $Godot -ArgumentList $arguments -PassThru -WindowStyle Hidden -RedirectStandardOutput "$log.out" -RedirectStandardError "$log.err"
    $null = $process.Handle
    if (-not $process.WaitForExit(600000)) { $process.Kill(); throw 'Godot не відповідає 10 хвилин' }
    $errors = @(Get-Content "$log.out", "$log.err" -Encoding UTF8 | Where-Object { $_ -match 'SCRIPT ERROR|Parse Error|Failed to load script' })
    if ($errors) { $errors | Select-Object -First 10 | Write-Host -ForegroundColor Red; throw 'У грі є помилки в коді. Виправте їх у Godot і запустіть ще раз.' }
    if ($process.ExitCode) { Get-Content "$log.err" -Encoding UTF8 -Tail 15 | Write-Host; throw "Godot завершився з кодом $($process.ExitCode)" }
}

# Що перетягнули: проєкт Godot чи зібрану гру. Повертає .pck зібраної гри або порожньо.
function Find-BuiltGame([string]$path, [string]$temp) {
    if (-not (Test-Path -LiteralPath $path)) { throw "Не знайдено: $path" }
    if ([IO.Path]::GetExtension($path) -eq ".zip") { Expand-Archive -LiteralPath $path $temp; $path = $temp }
    if (Test-Path -LiteralPath $path -PathType Leaf) {
        if ([IO.Path]::GetFileName($path) -eq "project.godot") { $script:Project = Split-Path $path; return }
        $pack = [IO.Path]::ChangeExtension($path, ".pck")
        if (-not (Test-Path -LiteralPath $pack)) { throw "Поруч немає $([IO.Path]::GetFileName($pack)). У Godot під час експорту вимкніть «Embed PCK» і перетягніть усю папку зі зібраною грою." }
    }
    else {
        $found = Get-ChildItem -LiteralPath $path -Recurse -Depth 2 -Filter project.godot -File | Select-Object -First 1
        if ($found) { $script:Project = $found.DirectoryName; return }
        $packs = @(Get-ChildItem -LiteralPath $path -Recurse -Depth 2 -Filter *.pck -File)
        if (-not $packs) { throw "Тут немає ні проєкту (project.godot), ні зібраної гри (.exe і .pck). Якщо є лише .exe, вимкніть «Embed PCK» під час експорту в Godot." }
        if ($packs.Count -gt 1) { throw "У папці кілька файлів .pck. Перетягніть саме той, що треба викласти." }
        $pack = $packs[0].FullName
    }
    if (-not (Test-Path -LiteralPath ([IO.Path]::ChangeExtension($pack, ".exe")))) { throw "Поруч із $([IO.Path]::GetFileName($pack)) немає .exe з такою самою назвою" }
    $pack
}

$stage = Join-Path ([IO.Path]::GetTempPath()) ("krp-game-" + [Guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory "$stage\project", "$stage\package", "$stage\appdata" | Out-Null
$oldAppData = $env:APPDATA; $oldLocal = $env:LOCALAPPDATA
try {
$built = if ($Drop) { Find-BuiltGame $Drop "$stage\dropped" }

if (-not $built) {
# Шляхи на цьому комп'ютері питаємо лише першого разу.
$saved = $null
if (Test-Path $settingsFile) { $saved = Get-Content $settingsFile -Raw -Encoding UTF8 | ConvertFrom-Json }
if (-not $Project -and $saved) { $Project = $saved.project }
if (-not $Godot -and $saved) { $Godot = $saved.godot }
if (-not $Project -or -not (Test-Path "$Project\project.godot")) { $Project = Select-Path 'Виберіть папку гри (де лежить project.godot)' $true }
if (-not (Test-Path "$Project\project.godot")) { throw 'У цій папці немає project.godot' }
if (-not $Godot -or -not (Test-Path $Godot)) { $Godot = Select-Path 'Виберіть програму Godot 4.8 (.exe)' $false }
[IO.File]::WriteAllText($settingsFile, (@{ project = $Project; godot = $Godot } | ConvertTo-Json), $utf8)
Write-Host "Викладаю проєкт: $Project"
}
else { Write-Host "Викладаю зібрану гру: $built" }

# Остання викладена версія.
# Питаємо сторінку випусків, а не API: в API лише 60 запитів на годину з однієї адреси, і їх витрачають лаунчери.
$old = $null
try {
    $request = [Net.WebRequest]::Create("https://github.com/$repository/releases/latest")
    $request.AllowAutoRedirect = $false; $request.UserAgent = 'KurahivkaPublisher'; $request.Timeout = 20000
    $response = $request.GetResponse(); $location = $response.Headers['Location']; $response.Close()
}
catch { throw "GitHub недоступний, перевірте інтернет і спробуйте ще раз ($($_.Exception.Message))" }
if ($location -match '/releases/tag/v?(\d+(?:\.\d+){1,3})$') { $old = [Version]$Matches[1] }
elseif ($location -notmatch '/releases$') { throw "GitHub відповів незрозуміло: $location" }
if (-not $Version) {
    $next = if ($old) { "$($old.Major).$($old.Minor + 1)" } else { '1.0' }
    if ($old) { Write-Host "Зараз викладено версію $old" }
    $Version = Read-Host "Номер нової версії (Enter — $next)"
    if (-not $Version) { $Version = $next }
}
if ($Version -notmatch '^\d{1,5}\.\d{1,5}(\.\d{1,5})?$') { throw 'Версія має бути числами через крапку, наприклад 17.37' }
if ($old -and [Version]$Version -le $old) { throw "Версія має бути більшою за $old" }
if (-not $Notes -and -not $BuildOnly) { $Notes = Read-Host 'Що нового? (один рядок, його побачать гравці)' }

    if ($built) {
        Write-Host "2/4 Копіюю зібрану гру..."
        Copy-Item -LiteralPath $built "$stage\package\$name.pck"
        Copy-Item -LiteralPath ([IO.Path]::ChangeExtension($built, ".exe")) "$stage\package\$name.exe"
    }
    else {
    # Рушій гри: вказаний .exe або той самий, що в попередньому випуску. Шаблони експорту не потрібні.
    if (-not $Engine) {
        if (-not $old) { throw 'Для першого випуску вкажіть -Engine: .exe гри, зібраний у Godot (Export, без Debug)' }
        Write-Host '1/4 Завантажую рушій із попередньої версії...'
       $ProgressPreference = 'SilentlyContinue'
        Invoke-WebRequest "https://github.com/$repository/releases/latest/download/$asset" -OutFile "$stage\previous.zip" -UseBasicParsing
        Expand-Archive "$stage\previous.zip" "$stage\previous"
        $Engine = "$stage\previous\$name.exe"
    }

    Write-Host '2/4 Збираю гру. Це може тривати кілька хвилин...'
    # Збираємо копію, щоб не чіпати проєкт і відкритий редактор.
    robocopy $Project "$stage\project" /E /XD "$Project\.git" "$Project\docs" "$Project\.claude" /NFL /NDL /NJH /NJS /NP /R:2 /W:1 | Out-Null
    if ($LASTEXITCODE -ge 8) { throw 'Не вдалося скопіювати проєкт' }
    $file = "$stage\project\project.godot"
    $text = [IO.File]::ReadAllText($file) -replace '(?m)^config/version=.*\r?\n', ''
    $text = ([regex]'(?m)^config/name=.*$').Replace($text, { param($m) $m.Value.TrimEnd("`r") + "`nconfig/version=`"$Version`"" }, 1)
    if ($text -notmatch 'config/version=') { throw 'У project.godot немає config/name' }
    [IO.File]::WriteAllText($file, $text, $utf8)
    # Godot сам кладе у збірку лише свої ресурси. Без *.bin у грі немає трави (maps/village/grass.bin).
    $file = "$stage\project\export_presets.cfg"
    $text = [regex]::Replace([IO.File]::ReadAllText($file), '(?m)^include_filter="([^"\r\n]*)"', { param($m)
        $list = @($m.Groups[1].Value.Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_ })
        if ($list -notcontains '*.bin') { $list += '*.bin' }
        'include_filter="' + ($list -join ',') + '"' })
    [IO.File]::WriteAllText($file, $text, $utf8)
    $preset = [regex]::Match([IO.File]::ReadAllText("$stage\project\export_presets.cfg"), '(?m)^name="(.+)"').Groups[1].Value
    $env:APPDATA = "$stage\appdata"; $env:LOCALAPPDATA = "$stage\appdata"
    Start-Godot @('--headless', '--path', "`"$stage\project`"", '--import') "$stage\import"
    Start-Godot @('--headless', '--path', "`"$stage\project`"", '--export-pack', "`"$preset`"", "`"$stage\package\$name.pck`"") "$stage\export"
    $env:APPDATA = $oldAppData; $env:LOCALAPPDATA = $oldLocal
    if (-not (Test-Path "$stage\package\$name.pck")) { throw 'Godot не створив файл гри' }
    Copy-Item $Engine "$stage\package\$name.exe"
    }
    # Гра без цього файлу запускається, але в селі немає трави. Згадка з res:// — це лише посилання з розкладки карти.
    $content = [Text.Encoding]::GetEncoding(28591).GetString([IO.File]::ReadAllBytes("$stage\package\$name.pck"))
    if ($content.Contains('maps/village/village_layout.json') -and $content -notmatch '(?<!res://)maps/village/grass\.bin') {
        throw 'У зібраній грі немає трави (файлу maps/village/grass.bin). У Godot відкрийте Project > Export > Resources, у полі «Filters to export non-resource files» впишіть *.bin і зберіть гру ще раз.'
    }
    $content = $null
    # Номер версії для гри. Кладемо завжди: лаунчер не прибирає старих файлів, тож застарілий номер лишився б у гравців.
    [IO.File]::WriteAllText("$stage\package\override.cfg", "[application]`n`nconfig/version=`"$Version`"`n", $utf8)

    Write-Host '3/4 Перевіряю, чи гра запускається...'
    $env:APPDATA = "$stage\appdata"; $env:LOCALAPPDATA = "$stage\appdata"
    $test = Start-Process "$stage\package\$name.exe" -ArgumentList '--headless', '--quit-after', '120', '--', '--join=127.0.0.1:9' -PassThru -WindowStyle Hidden -RedirectStandardOutput "$stage\run.out" -RedirectStandardError "$stage\run.err"
    $null = $test.Handle
    if (-not $test.WaitForExit(90000)) { $test.Kill(); throw 'Зібрана гра зависла під час перевірки' }
    $env:APPDATA = $oldAppData; $env:LOCALAPPDATA = $oldLocal
    $broken = @(Get-Content "$stage\run.out", "$stage\run.err" -Encoding UTF8 | Where-Object { $_ -match 'SCRIPT ERROR|Parse Error|Failed to load' })
    if ($test.ExitCode -or $broken) { $broken | Select-Object -First 10 | Write-Host -ForegroundColor Red; throw "Зібрана гра не запускається (код $($test.ExitCode))" }

    # Гра має розуміти адресу сервера від лаунчера, інакше «Грати» нікуди не заведе.
    if (-not (Get-Content "$stage\run.out" -Encoding UTF8 | Where-Object { $_ -match "Підключення до 127\.0\.0\.1:9" })) {
        throw "Ця копія гри не вміє заходити на сервер із лаунчера. Потрібен проєкт версії 17.36 або новішої (scripts\multiplayer\network.gd, scenes\ui\main.gd, scenes\ui\net_handshake.gd)."
    }

    $files = [ordered]@{}
    foreach ($item in "$name.exe", "$name.pck", "override.cfg") { $files[$item] = (Get-FileHash "$stage\package\$item" -Algorithm SHA256).Hash.ToLower() }
    [IO.File]::WriteAllText("$stage\package\version.json", ([ordered]@{ version = $Version; files = $files } | ConvertTo-Json), $utf8)
    if (-not $Output) { $Output = Join-Path $PSScriptRoot 'build' }
    New-Item -ItemType Directory -Force $Output | Out-Null
    $zip = Join-Path $Output $asset
    if (Test-Path $zip) { [IO.File]::Delete($zip) }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::CreateFromDirectory("$stage\package", $zip, [IO.Compression.CompressionLevel]::Optimal, $false)
    '{0}: {1:N0} MB' -f $zip, ((Get-Item $zip).Length / 1MB)
    if ($BuildOnly) { return }

    Write-Host '4/4 Викладаю на GitHub...'
    [IO.File]::WriteAllText("$stage\notes.md", $Notes, $utf8)
    $gh = Get-Command gh -ErrorAction SilentlyContinue
    if ($gh) { cmd /c 'gh auth status --hostname github.com >nul 2>nul'; if ($LASTEXITCODE) { $gh = $null } }
    if ($gh) {
        # Поки файл завантажується, випуск лишається чернеткою, тож гравці не побачать його недокачаним.
        gh release create "v$Version" $zip --repo $repository --title "v$Version" --notes-file "$stage\notes.md"
        if ($LASTEXITCODE) { throw 'GitHub не прийняв випуск. Перевірте інтернет і чи має ваш акаунт доступ до репозиторію.' }
        Write-Host "Готово! Версію $Version викладено, лаунчери побачать її протягом 5 хвилин." -ForegroundColor Green
    }
    else {
        Write-Host 'Програми gh немає або в неї не ввійдено. Зараз відкриються сторінка GitHub і папка з файлом.' -ForegroundColor Yellow
        Write-Host "Перетягніть $asset на сторінку, дочекайтеся завантаження й натисніть Publish release." -ForegroundColor Yellow
        Start-Process ("https://github.com/$repository/releases/new?tag=v$Version&title=v$Version&body=" + [Uri]::EscapeDataString($Notes))
        Start-Process explorer.exe "/select,`"$zip`""
    }
}
finally {
    $env:APPDATA = $oldAppData; $env:LOCALAPPDATA = $oldLocal
    Remove-Item $stage -Recurse -Force -ErrorAction SilentlyContinue
}
