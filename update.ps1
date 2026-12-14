# TKS 리포트 → GitHub 동기화 (머신 독립 — 노트북/사무실 어디서든 동작)
# 날짜별 원본을 연도별 폴더에서 읽어 종류별 GitHub 디렉터리로 동기화
# 실행: 같은 폴더의 "동기화.bat" 더블클릭 (또는 우클릭 → PowerShell에서 실행)

$ErrorActionPreference = "Stop"
$repo = $PSScriptRoot                                   # 이 스크립트가 있는 폴더 = repo (경로 하드코딩 X)

# OneDrive 루트 자동 감지 (개인/회사 환경변수 둘 다 대비)
$od = $env:OneDrive; if (-not $od) { $od = $env:OneDriveConsumer }
# 리포트 원본 폴더명 자동 감지 (THCI데일리리포트 = 실제, TKS데일리리포트 = 구명칭 호환)
$sig = Join-Path $od "문서\시그널리포트"
$base = $null
foreach ($n in @("THCI데일리리포트", "TKS데일리리포트")) {
    $cand = Join-Path $sig $n
    if (Test-Path $cand) { $base = $cand; break }
}
if (-not $base) {
    Write-Host "[!] 리포트 원본 폴더를 못 찾음:`n    $sig\(THCI|TKS)데일리리포트`n    이 PC의 OneDrive 경로를 확인하세요." -ForegroundColor Yellow
    exit 1
}

Set-Location -LiteralPath $repo
function Invoke-ReportGit {
    & git @args
    if ($LASTEXITCODE -ne 0) { throw "git $($args[0]) 실패 (exit $LASTEXITCODE)" }
}
try {
    Invoke-ReportGit pull --ff-only
    $map = @{ '시장정리'='reports'; '장전프리핑'='premarket'; '특징주'='teukju' }
    $folders = @(Get-ChildItem -LiteralPath $base -Directory | Where-Object {
        $_.Name -match '^[0-9]{4}_(시장정리|장전프리핑|특징주)$' -or $_.Name -eq '종목분석리포트'
    })
    if (-not ($folders | Where-Object { $_.Name -match '^[0-9]{4}_' })) { throw "연도별 원본 폴더 없음: $base" }
    $plan = @{}
    foreach ($folder in $folders) {
        $dest = 'analysis'
        if ($folder.Name -match '^([0-9]{4})_(.+)$') { $dest = $map[$Matches[2]] }
        foreach ($file in Get-ChildItem -LiteralPath $folder.FullName -File -Filter '*.md') {
            $rel = "$dest/" + $file.Name
            if ($plan.ContainsKey($rel)) { throw "연도 폴더 간 파일명 중복: $rel" }
            $plan[$rel] = $file.FullName
        }
    }
    if (-not $plan.Count) { throw '동기화할 원본 MD 없음' }
    # 기존 스테이징, 삭제 및 다른 작업 파일은 커밋하지 않는다.
    git diff --cached --quiet
    if ($LASTEXITCODE -ne 0) { throw 'Git 스테이징 상태 확인 필요' }
    foreach ($dest in @('reports','premarket','teukju','analysis')) {
        New-Item -ItemType Directory -Path (Join-Path $repo $dest) -Force | Out-Null
    }
    $batch = @()
    foreach ($rel in $plan.Keys) {
        $batch += $rel
        $target = Join-Path $repo $rel
        $src = $plan[$rel]
        if ((Test-Path -LiteralPath $target -PathType Leaf) -and
            ((Get-FileHash -LiteralPath $src).Hash -eq (Get-FileHash -LiteralPath $target).Hash)) { continue }
        Copy-Item -LiteralPath $src -Destination $target -Force
    }
    for ($i=0; $i -lt $batch.Count; $i+=40) {
        $chunk = $batch[$i..([Math]::Min($i+39,$batch.Count-1))]
        Invoke-ReportGit --literal-pathspecs add -- @chunk
    }
    git diff --cached --quiet
    if ($LASTEXITCODE -eq 1) {
        Invoke-ReportGit commit -m ("reports update " + (Get-Date -Format "yyyy-MM-dd HH:mm"))
    } elseif ($LASTEXITCODE -ne 0) { throw '변경 확인 실패' }
    # 이전 실행에서 push만 실패했다면 파일 변경이 없어도 다시 보낸다.
    $pending = Invoke-ReportGit rev-list --count '@{upstream}..HEAD'
    if ([int]$pending -gt 0) {
        $other = @(Invoke-ReportGit log --format=%s '@{upstream}..HEAD' | Where-Object { $_ -notmatch '^reports update [0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}$' })
        if ($other.Count) { throw '리포트 외 미전송 커밋 확인 필요' }
        Invoke-ReportGit push
        Write-Host "[OK] 리포트 push 성공" -ForegroundColor Green
    } else {
        Write-Host "[i] 변경된 리포트 없음" -ForegroundColor Cyan
    }
} catch {
    Write-Host "[!] 동기화 실패: $_" -ForegroundColor Red
    exit 1
}
