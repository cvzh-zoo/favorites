# 首次在某一台电脑上运行：给这台电脑起个名字，并装上保护钩子
#
# 用法（任选一种）：
#   1) 双击仓库根目录的「双机同步.cmd」，它会自动先跑这个脚本
#   2) 手动执行：powershell -NoProfile -ExecutionPolicy Bypass -File tools\setup-machine.ps1
#
# 这个脚本只改本机的东西（.machine 文件、.git\hooks、仓库级 git config），
# 不改数据文件，也不会提交或推送任何东西。

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }

. (Join-Path $PSScriptRoot 'machine.ps1')

$repo = Get-RepoRoot (Split-Path -Parent $PSScriptRoot)
if (-not $repo) { Stop-WithMessage '没找到 Git 仓库，请到 favorites 目录里再运行。' }

Write-Host ''
Write-Host '============================================================'
Write-Host '  双机协作 · 本机初始化' -ForegroundColor Cyan
Write-Host '============================================================'
Write-Host ''
Write-Host ("  仓库：{0}" -f $repo)
Write-Host ("  主机：{0}" -f $env:COMPUTERNAME)
Write-Host ''

$existing = Get-MachineLabel $repo
if ($existing) {
    Write-Host ("  这台电脑目前标记为：【{0}】" -f $existing) -ForegroundColor Green
    Write-Host ''
    Write-Host '  1) 保持不变' -ForegroundColor Gray
    Write-Host '  2) 改成别的名字' -ForegroundColor Gray
    $ans = Read-Host '  选哪个？（直接回车 = 保持不变）'
    if ($ans.Trim() -eq '2') {
        $ans = Read-Host '  这台电脑叫什么？'
        $label = $ans.Trim()
        if (-not $label) { Stop-WithMessage '名字不能为空。' }
    } else {
        $label = $existing
    }
} else {
    Write-Host '  这台电脑还没标记过，选一个身份：' -ForegroundColor Yellow
    Write-Host ''
    Write-Host '    1) 工作电脑' -ForegroundColor Cyan
    Write-Host '    2) 家庭电脑' -ForegroundColor Magenta
    Write-Host '    3) 自己起一个名字' -ForegroundColor Gray
    Write-Host ''
    $ans = Read-Host '  输入编号（直接回车 = 1 工作电脑）'
    switch ($ans.Trim()) {
        '' { $label = '工作电脑' }
        '1' { $label = '工作电脑' }
        '2' { $label = '家庭电脑' }
        default { $label = $ans.Trim() }
    }
    if (-not $label) { Stop-WithMessage '名字不能为空。' }
}

Set-MachineLabel $repo $label
Write-Host ''
Write-Host ("  [OK] 标记完成：【{0}】" -f $label) -ForegroundColor Green

# 装钩子
$hooks = Install-MachineHooks $repo
if ($hooks.Count -gt 0) {
    Write-Host ("  [OK] 已安装保护钩子：{0}" -f ($hooks -join ', ')) -ForegroundColor Green
} else {
    Write-Host '  [!] 没找到 tools\hooks，跳过钩子安装' -ForegroundColor Yellow
}

# 仓库级配置：记下机器名 + 一个好记的 git sync 别名
# 别名必须带 ! 前缀，否则 git 会把它当成 git 自己的子命令（报 "not a git command"）
[void](Invoke-GitRaw @('-C', $repo, 'config', 'machine.label', $label))
[void](Invoke-GitRaw @('-C', $repo, 'config', 'alias.sync', '!powershell -NoProfile -ExecutionPolicy Bypass -File tools/sync.ps1'))
# 中文文件名直接显示，不转义成八进制（git status 里更易读）
[void](Invoke-GitRaw @('-C', $repo, 'config', 'core.quotepath', 'false'))

Write-Host '  [OK] 已设置 git config machine.label 和 git sync 别名' -ForegroundColor Green

Write-Host ''
Write-Host '------------------------------------------------------------'
Write-Host '  现在可以直接用了：'
Write-Host ''
Write-Host '    双击「双机同步.cmd」           拉取 + 校验 + 推送一步到位'
Write-Host '    git sync                       同上（在仓库目录里敲）'
Write-Host '    git sync -StatusOnly            只看状态，不动任何东西'
Write-Host ''
Write-Host '  另一台电脑要做的事：'
Write-Host '    1) 在那台电脑上 git pull，把这些脚本拉下来'
Write-Host '    2) 双击「双机同步.cmd」，按提示选「工作电脑」或「家庭电脑」'
Write-Host ''
Write-Host '  保护效果：'
Write-Host '    · 远端有这台电脑还没有的提交 → 直接 git push 会被拦住'
Write-Host '    · 提交信息自动带上 Machine: xxx，分得清是哪台电脑推的'
Write-Host '------------------------------------------------------------'
Write-Host ''
