# Installs NOCA for Windows for the current user. Everything downloaded is pinned and checked.
param([switch]$NoShortcut)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$LlamaTag = 'b13604'
$LlamaSha = '93bcd6979ef190fe4b42358e9bb2fdd2f46a9472ca67c5bf060ec00e883bd51c'
$ModelRev = 'daeb8e2d528a760970442092f6bf1e55c3b659eb'
$ModelName = 'Qwen3-1.7B-Q4_K_M.gguf'
$ModelSha = 'd2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5'

$root = if ($env:NOCA_HOME) { $env:NOCA_HOME } else { Join-Path $env:LOCALAPPDATA 'NOCA' }
New-Item -ItemType Directory -Force "$root\models", "$root\llama" | Out-Null

function Get-Pinned($url, $path, $sha) {
    if (-not (Test-Path $path) -or (Get-FileHash $path -Algorithm SHA256).Hash -ne $sha) {
        curl.exe --fail --location --retry 3 --proto '=https' --output $path $url
        if ($LASTEXITCODE) { throw "Download failed: $url" }
        if ((Get-FileHash $path -Algorithm SHA256).Hash -ne $sha) {
            Remove-Item $path
            throw "Checksum mismatch: $url"
        }
    }
}

Write-Host '1/4 Python environment...'
if (Get-Command py -ErrorAction SilentlyContinue) { py -3.12 -m venv "$root\venv" }
else { python -c "import sys; sys.exit(sys.version_info[:2] != (3, 12))"; if (-not $LASTEXITCODE) { python -m venv "$root\venv" } }
if (-not (Test-Path "$root\venv\Scripts\python.exe")) { throw 'Python 3.12 is required: winget install Python.Python.3.12' }
$python = "$root\venv\Scripts\python.exe"
& $python -m pip install --quiet --require-hashes --only-binary ':all:' -r "$PSScriptRoot\requirements.lock"
if ($LASTEXITCODE) { throw 'pip install failed' }

Write-Host "2/4 llama.cpp $LlamaTag (CPU)..."
Get-Pinned "https://github.com/ggml-org/llama.cpp/releases/download/$LlamaTag/llama-$LlamaTag-bin-win-cpu-x64.zip" "$root\llama.zip" $LlamaSha
Expand-Archive "$root\llama.zip" "$root\llama" -Force

Write-Host '3/4 Model (1.3 GB, once)...'
Get-Pinned "https://huggingface.co/ggml-org/Qwen3-1.7B-GGUF/resolve/$ModelRev/$ModelName" "$root\models\$ModelName" $ModelSha

if (-not $NoShortcut) {
    $link = (New-Object -ComObject WScript.Shell).CreateShortcut("$env:APPDATA\Microsoft\Windows\Start Menu\Programs\NOCA.lnk")
    $link.TargetPath = "$root\venv\Scripts\pythonw.exe"
    $link.Arguments = "`"$PSScriptRoot\noca\app.py`""
    $link.Save()
}

Write-Host '4/4 Checking the model answers...'
& $python "$PSScriptRoot\noca\app.py" --health
if ($LASTEXITCODE) { throw "The model check failed. Logs are in $root" }
Write-Host 'Done. Open NOCA from the Start menu.'
