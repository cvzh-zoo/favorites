# 双机同步：拉取 → 本地校验 → 推送
#
# 用法：
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools\sync.ps1
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools\sync.ps1 -StatusOnly
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools\sync.ps1 -Commit "新增两条条目"
#
# 参数：
#   -StatusOnly   只看状态（远端有没有别人的新提交），不改任何东西
#   -NoBuild      跳过 node build.mjs / check.mjs 本地校验
#   -Commit "说明" 把当前改动先提交，再推送
#
# 设计原则：宁可停下来问你，也不替你覆盖掉另一台电脑刚提交的数据。

param(
    [switch]$StatusOnly,
    [switch]$NoBuild,
    [string]$Commit = ''
)

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }
try { $OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }

. (Join-Path $PSScriptRoot 'machine.ps1')

function Git-Count([string[]]$a) {
    $r = Invoke-GitRaw $a
    $n = 0
    if ([int]::TryParse(($r.Text -split "`n" | Select-Object -First 1).Trim(), [ref]$n)) { return $n }
    return 0
}

function Write-List([string]$text, [string]$color) {
    if (-not $text) { return }
    ($text -split "`n") | Where-Object { $_.Trim() } | ForEach-Object {
        Write-Host ("    " + $_.Trim()) -ForegroundColor $color
    }
}

# ------------------------------------------------------------------
$repo = Get-RepoRoot (Split-Path -Parent $PSScriptRoot)
if (-not $repo) { Stop-WithMessage '没找到 Git 仓库，请到 favorites 目录里再运行。' }

$label = Get-MachineLabel $repo
if (-not $label) {
    Write-Host ''
    Write-Host '  这台电脑还没有标记身份，先做一次初始化：' -ForegroundColor Yellow
    Write-Host ''
    & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'setup-machine.ps1')
    $label = Get-MachineLabel $repo
    if (-not $label) { Stop-WithMessage '初始化没有完成，已中止。' }
}

Write-MachineBanner $repo $label

$branch = (Invoke-GitRaw @('-C', $repo, 'rev-parse', '--abbrev-ref', 'HEAD')).Text
if ($branch -ne 'main') {
    Stop-WithMessage ("当前分支是「{0}」，不是 main。为安全起见本脚本只在 main 上工作。" -f $branch)
}

Push-Location $repo
try {
    # ---------------- 1. 取远端最新状态 ----------------
    Write-Host '  [1/5] 读取远端最新状态...' -ForegroundColor Cyan
    $fetch = Invoke-GitRaw @('fetch', 'origin', 'main')
    if ($fetch.Code -ne 0) {
        Write-Host '      ! 连不上远端（网络问题，或还没配好 SSH 密钥）' -ForegroundColor Yellow
        Write-List $fetch.Text 'DarkYellow'
        Write-Host ''
        Write-Host '      本机改动一律照常保留，什么都没动。' -ForegroundColor Gray
        exit 2
    }

    $behind = Git-Count @('rev-list', '--count', 'HEAD..origin/main')
    $ahead = Git-Count @('rev-list', '--count', 'origin/main..HEAD')
    $dirty = (Invoke-GitRaw @('status', '--porcelain')).Text

    if ($behind -gt 0) {
        Write-Host ("      远端有 {0} 个新提交（本地领先 {1} 个）：" -f $behind, $ahead) -ForegroundColor Yellow
        Write-List (Invoke-GitRaw @('log', '--oneline', '--no-decorate', 'HEAD..origin/main')).Text 'DarkYellow'
    } else {
        Write-Host '      远端没有新提交，两台电脑已经同步。' -ForegroundColor Green
    }

    if ($dirty) {
        $n = ($dirty -split "`n" | Where-Object { $_.Trim() }).Count
        Write-Host ("      本机有 {0} 个文件未提交：" -f $n) -ForegroundColor Yellow
        Write-List (($dirty -split "`n" | Select-Object -First 12) -join "`n") 'DarkYellow'
    }

    if ($StatusOnly) {
        Write-Host ''
        Write-Host '  只看状态模式，什么都没改。' -ForegroundColor Gray
        Write-Host ("    本地领先远端：{0} 个提交" -f $ahead) -ForegroundColor Gray
        Write-Host ("    本地落后远端：{0} 个提交" -f $behind) -ForegroundColor Gray
        Write-Host ''
        exit 0
    }

    # ---------------- 2. 有未提交改动 → 先暂存，避免和拉取打架 ----------------
    $stashed = $false
    if ($dirty) {
        Write-Host '  [2/5] 暂存本机未提交改动（同步完自动恢复）...' -ForegroundColor Cyan
        $st = Invoke-GitRaw @('stash', 'push', '-u', '-m', ("同步前自动暂存 @ {0}" -f $label))
        if ($st.Code -eq 0) {
            $stashed = $true
            Write-Host '      已暂存。' -ForegroundColor Green
        } else {
            Write-Host '      暂存失败，继续（不改动任何内容）。' -ForegroundColor Yellow
        }
    } else {
        Write-Host '  [2/5] 本机没有未提交改动。' -ForegroundColor Cyan
    }

    # ---------------- 3. 拉取远端提交 ----------------
    Write-Host '  [3/5] 拉取远端提交...' -ForegroundColor Cyan
    if ($behind -gt 0) {
        $remoteData = (Invoke-GitRaw @('log', '--oneline', 'HEAD..origin/main', '--', 'data/')).Text
        $localData = (Invoke-GitRaw @('log', '--oneline', 'origin/main..HEAD', '--', 'data/')).Text
        if ($remoteData -and $localData) {
            Write-Host ''
            Write-Host '  ============================================================' -ForegroundColor Red
            Write-Host '   注意：两台电脑都改过 data/ 目录下的数据文件' -ForegroundColor Red
            Write-Host '  ============================================================' -ForegroundColor Red
            Write-Host ''
            Write-Host '   远端（另一台电脑）改的是：' -ForegroundColor DarkYellow
            Write-List $remoteData 'DarkYellow'
            Write-Host '   这台电脑未推送的改动是：' -ForegroundColor DarkYellow
            Write-List $localData 'DarkYellow'
            Write-Host ''
            Write-Host '   脚本会试着 rebase 一次；真冲突了会自动撤销，本机改动不会丢。' -ForegroundColor Gray
            Write-Host ''
        }

        $pull = Invoke-GitRaw @('pull', '--rebase', 'origin', 'main')
        if ($pull.Code -ne 0) {
            [void](Invoke-GitRaw @('rebase', '--abort'))
            Write-Host ''
            Write-Host '  ============================================================' -ForegroundColor Red
            Write-Host '   拉取时冲突了，已撤销 rebase，本机状态原样保留' -ForegroundColor Red
            Write-Host '  ============================================================' -ForegroundColor Red
            Write-Host ''
            Write-Host '  远端新增的提交：' -ForegroundColor Yellow
            Write-List (Invoke-GitRaw @('log', '--oneline', '--no-decorate', 'HEAD..origin/main')).Text 'DarkYellow'
            Write-Host ''
            Write-Host '  处理办法（选一个）：' -ForegroundColor Cyan
            Write-Host '    · 看看远端那几条提交改了什么，把本机的改动手动对齐后再跑一次本脚本'
            Write-Host '    · 确定本机改动不要了： git reset --hard origin/main'
            Write-Host '    · 确定远端改动不要了： git push --force-with-lease origin main'
            Write-Host ''
            exit 3
        }
        Write-Host ("      已合并 {0} 个远端提交。" -f $behind) -ForegroundColor Green
    } else {
        Write-Host '      不用拉，已经是最新的。' -ForegroundColor Green
    }

    # ---------------- 4. 恢复暂存 ----------------
    if ($stashed) {
        $pop = Invoke-GitRaw @('stash', 'pop')
        if ($pop.Code -ne 0) {
            Write-Host ''
            Write-Host '  ! 暂存的改动恢复时和远端冲突了，改动仍安全地留在 stash 里：' -ForegroundColor Yellow
            Write-Host '      git stash list            查看' -ForegroundColor DarkYellow
            Write-Host '      git stash show -p stash@{0}   看内容' -ForegroundColor DarkYellow
            Write-Host '  ! 本次不提交也不推送，先请你看清楚。' -ForegroundColor Yellow
            Write-Host ''
            exit 4
        }
        Write-Host '      未提交改动已恢复。' -ForegroundColor Green
    }

    # ---------------- 5. 本地校验 ----------------
    Write-Host '  [4/5] 本地校验...' -ForegroundColor Cyan
    if ($NoBuild) {
        Write-Host '      跳过（-NoBuild）。' -ForegroundColor Gray
    } else {
        Write-Host '      favorites 是零依赖静态站，没有构建步骤，跳过校验。' -ForegroundColor Gray
        Write-Host '      仓库里是什么，线上就是什么，push 前请自行确认。' -ForegroundColor Gray
    }

    # ---------------- 6. 提交（可选） ----------------
    $dirty2 = (Invoke-GitRaw @('status', '--porcelain')).Text
    if ($dirty2 -and $Commit) {
        Write-Host '  [5/5] 提交本机改动...' -ForegroundColor Cyan
        [void](Invoke-GitRaw @('add', '-A'))
        $cm = Invoke-GitRaw @('commit', '-m', $Commit)
        if ($cm.Code -ne 0) {
            Write-Host '  ! 提交失败：' -ForegroundColor Red
            Write-List $cm.Text 'Red'
            exit 7
        }
        $ahead = Git-Count @('rev-list', '--count', 'origin/main..HEAD')
        Write-Host ('      已提交，现在本地领先 ' + $ahead + ' 个提交。') -ForegroundColor Green
    } elseif ($dirty2) {
        Write-Host '  [5/5] 推送...' -ForegroundColor Cyan
        Write-Host '      还有改动没提交。想一起推就用：' -ForegroundColor Gray
        Write-Host '        双机同步.cmd -Commit "你的提交说明"' -ForegroundColor DarkGray
        Write-Host '      或者自己 git add && git commit 之后再跑一次本脚本。' -ForegroundColor Gray
    } else {
        Write-Host '  [5/5] 推送...' -ForegroundColor Cyan
    }

    # ---------------- 7. 推送 ----------------
    $ahead = Git-Count @('rev-list', '--count', 'origin/main..HEAD')
    if ($ahead -gt 0) {
        $push = Invoke-GitRaw @('push', 'origin', 'main')
        if ($push.Code -ne 0) {
            Write-Host ''
            Write-Host '  ! 推送被拒绝：' -ForegroundColor Red
            Write-List $push.Text 'Red'
            Write-Host ''
            Write-Host '    多半是远端在你处理期间又有了新提交，再跑一次本脚本即可。' -ForegroundColor Gray
            exit 8
        }
        Write-Host ("      已推送 {0} 个提交。" -f $ahead) -ForegroundColor Green
        Write-Host '      Cloudflare 会在 30~60 秒后自动重建上线。' -ForegroundColor DarkGray
    } else {
        Write-Host '      没有要推送的提交，远端已经是最新。' -ForegroundColor Gray
    }

    # ---------------- 收尾 ----------------
    $finalBehind = Git-Count @('rev-list', '--count', 'HEAD..origin/main')
    $finalAhead = Git-Count @('rev-list', '--count', 'origin/main..HEAD')
    $finalDirty = (Invoke-GitRaw @('status', '--porcelain')).Text
    $finalCount = 0
    if ($finalDirty) { $finalCount = ($finalDirty -split "`n" | Where-Object { $_.Trim() }).Count }
    Write-Host ''
    Write-Host '------------------------------------------------------------'
    Write-Host ("  本机：{0}" -f $label) -ForegroundColor (Get-MachineColor $label)
    Write-Host ("  HEAD      : {0}" -f (Invoke-GitRaw @('rev-parse', '--short', 'HEAD')).Text)
    Write-Host ("  领先远端  : {0}" -f $finalAhead)
    Write-Host ("  落后远端  : {0}" -f $finalBehind)
    Write-Host ("  未提交改动: {0}" -f $finalCount)
    Write-Host '------------------------------------------------------------'
    Write-Host ''
} finally {
    Pop-Location
}
