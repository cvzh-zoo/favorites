# 双机协作公共函数
# 被 setup-machine.ps1 与 sync.ps1 点源加载（. "tools\machine.ps1"）
#
# 这台电脑的身份记在仓库根目录的 .machine 文件里（已加入 .gitignore，不进版本库），
# 两台电脑各有一份，内容不同，例如：
#   工作电脑 → .machine 内容为「工作电脑」
#   家庭电脑 → .machine 内容为「家庭电脑」

$script:MachineFileName = '.machine'
$script:HookNames = @('pre-push', 'commit-msg')

# 跑 git 命令的统一封装。
# 关键点：$ErrorActionPreference='Stop' 时，git 往 stderr 写一行（哪怕只是 warning）
# 会被 PowerShell 当成致命错误直接中断脚本；PS 7.4+ 还会在退出码非 0 时抛异常。
# 所以这里临时把 ErrorActionPreference 调成 Continue，改用退出码判断成败。
function Invoke-GitRaw {
    param([string[]]$Arguments)
    $old = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $out = $null
    $code = 0
    try {
        $out = & git @Arguments 2>&1
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $old
    }
    $text = ''
    if ($null -ne $out) { $text = (($out | ForEach-Object { if ($_ -is [System.Management.Automation.ErrorRecord]) { $_.ToString() } else { $_ } }) | Out-String).Trim() }
    return @{ Text = $text; Code = $code }
}

# 同上，但跑 node
function Invoke-NodeRaw {
    param([string[]]$Arguments)
    $old = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $out = $null
    $code = 0
    try {
        $out = & node @Arguments 2>&1
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $old
    }
    $text = ''
    if ($null -ne $out) { $text = (($out | ForEach-Object { if ($_ -is [System.Management.Automation.ErrorRecord]) { $_.ToString() } else { $_ } }) | Out-String).Trim() }
    return @{ Text = $text; Code = $code }
}

# 仓库根目录（.git 所在目录），不在仓库里返回 $null
# 优先用调用方给的目录（tools 的上一级），这样在任何 cwd 下都能跑
function Get-RepoRoot {
    param([string]$StartDir)
    if ($StartDir) {
        try {
            $c = (Resolve-Path -LiteralPath $StartDir).Path
            if (Test-Path -LiteralPath (Join-Path $c '.git')) { return $c }
        } catch { }
    }
    $r = Invoke-GitRaw @('rev-parse', '--show-toplevel')
    if ($r.Code -ne 0 -or -not $r.Text) { return $null }
    return ($r.Text -split "`n" | Select-Object -First 1).Trim()
}

# 读这台电脑的标记，没标记返回 $null
function Get-MachineLabel([string]$repo) {
    if (-not $repo) { return $null }
    $f = Join-Path $repo $script:MachineFileName
    if (-not (Test-Path -LiteralPath $f)) { return $null }
    try {
        $t = (Get-Content -LiteralPath $f -Raw -Encoding UTF8).Trim()
    } catch {
        return $null
    }
    if ($t) { return $t }
    return $null
}

# 写这台电脑的标记（UTF-8 无 BOM，兼容两端 shell 读取）
function Set-MachineLabel([string]$repo, [string]$label) {
    $f = Join-Path $repo $script:MachineFileName
    $enc = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($f, $label, $enc)
}

# 不同机器给不同颜色，终端里一眼分得出来
function Get-MachineColor([string]$label) {
    if ($label -match '工作') { return 'Cyan' }
    if ($label -match '家庭') { return 'Magenta' }
    return 'Yellow'
}

# 把 tools\hooks 里的钩子装进 .git\hooks（每台电脑各装各的，不进版本库）
function Install-MachineHooks([string]$repo) {
    $src = Join-Path $repo 'tools\hooks'
    $dst = Join-Path $repo '.git\hooks'
    if (-not (Test-Path -LiteralPath $src)) { return @() }
    if (-not (Test-Path -LiteralPath $dst)) { New-Item -ItemType Directory -Force -Path $dst | Out-Null }
    $enc = New-Object System.Text.UTF8Encoding($false)
    $done = @()
    foreach ($name in $script:HookNames) {
        $s = Join-Path $src $name
        if (-not (Test-Path -LiteralPath $s)) { continue }
        $d = Join-Path $dst $name
        $txt = [System.IO.File]::ReadAllText($s) -replace "`r`n", "`n"
        [System.IO.File]::WriteAllText($d, $txt, $enc)
        $done += $name
    }
    return $done
}

# 顶部横幅：最醒目的位置写清楚「你现在在哪台电脑上」
function Write-MachineBanner([string]$repo, [string]$label) {
    $color = Get-MachineColor $label
    $hostName = $env:COMPUTERNAME
    $when = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $line = '=' * 62
    Write-Host ''
    Write-Host $line -ForegroundColor $color
    Write-Host ("  [{0}]  {1}  {2}" -f $label, $hostName, $when) -ForegroundColor $color
    Write-Host ("  仓库：{0}" -f $repo) -ForegroundColor DarkGray
    Write-Host $line -ForegroundColor $color
    Write-Host ''
}

# 统一的错误退出
function Stop-WithMessage([string]$msg) {
    Write-Host ''
    Write-Host ('!! ' + $msg) -ForegroundColor Red
    Write-Host ''
    exit 1
}
