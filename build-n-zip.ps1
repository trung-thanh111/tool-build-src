#Requires -Version 5.1

param(
    [string]$ProjectPath = '',
    [ValidateSet('auto', 'npm', 'pnpm')]
    [string]$PackageManager = 'auto',
    [ValidateSet('', 'shared-root', 'shared-public', 'vps')]
    [string]$Target = '',
    [string]$AppUrl = '',
    [Alias('ExportProductInfo')]
    [switch]$GenerateProductDocx,
    [string]$ProductSchemaSql = '',
    [ValidateSet('auto', 'technology', 'fnb', 'real_estate', 'education', 'furniture', 'sanitary', 'fashion', 'cosmetic', 'construction', 'default')]
    [string]$ProductBusinessType = 'auto',
    [string]$ProductBrandName = '',
    [int]$ProductSampleCount = 8,
    [switch]$SkipFrontendBuild,
    [switch]$NoPreviewProtection,
    [switch]$NoAssetObfuscation,
    [switch]$AggressiveJsObfuscation,
    # Danh sách domain/subdomain ĐƯỢC PHÉP nhúng iframe trang demo, phân
    # tách bằng dấu phẩy. Ví dụ: "https://mintstack.vn,https://showcase.mintstack.vn"
    # Domain không có trong danh sách này sẽ bị trình duyệt tự chặn không
    # cho nhúng iframe (CSP frame-ancestors), và do đó cũng không bao giờ
    # chạm tới được bước tải asset CSS/JS/ảnh.
    [string]$AllowedIframeDomains = '',
    [switch]$NoPause
)

$ErrorActionPreference = 'Stop'

function Show-Header {
    Clear-Host
    Write-Host "  ┌────────────────────────────────────────────────────────┐" -ForegroundColor Cyan
    Write-Host "  │       LARAVEL PREVIEW BUILDER - FIXED PRODUCTION       │" -ForegroundColor Cyan
    Write-Host "  │        Shared Hosting / VPS Auto Packager              │" -ForegroundColor Cyan
    Write-Host "  └────────────────────────────────────────────────────────┘" -ForegroundColor Cyan
    Write-Host ""
}
function Write-Step($num, $msg) { Write-Host "  [$num] $msg" -ForegroundColor Cyan }
function Write-Ok($msg) { Write-Host "       ✔ $msg" -ForegroundColor Green }
function Write-Warn($msg) { Write-Host "       ⚠ $msg" -ForegroundColor Yellow }
function Write-Fail($msg) { Write-Host "       ✖ $msg" -ForegroundColor Red }
function Write-Info($msg) { Write-Host "       ℹ $msg" -ForegroundColor Gray }
function Write-Divider { Write-Host ("  " + ("─" * 58)) -ForegroundColor Gray }
function Pause-End { if (-not $NoPause) { Read-Host "  Nhấn Enter để thoát..." | Out-Null } }

function Resolve-ProjectPath([string]$Path) {
    if (-not $Path) { return '' }
    $Path = $Path.Trim().Trim('"').Trim("'")
    $resolved = Resolve-Path $Path -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty Path
    if (-not $resolved) { return '' }
    return $resolved
}

function Ensure-Command([string]$Name, [string]$InstallHint) {
    if (-not (Get-Command $Name -ErrorAction SilentlyContinue)) {
        throw "Không tìm thấy lệnh '$Name'. $InstallHint"
    }
}

# ============================================================
# PHÂN TÍCH ASSET TRƯỚC BUILD - PHÁT HIỆN VẤN ĐỀ SỚM
# ============================================================
# Quét project tìm tất cả CSS/JS/ảnh/font, xác định đâu là asset
# Vite, đâu là asset tĩnh, và cảnh báo nếu có vấn đề tiềm ẩn.
function Test-PreBuildAssets([string]$SrcPath) {
    Write-Host ""
    Write-Host "  [PRE-BUILD] Phân tích asset trước khi build..." -ForegroundColor Cyan

    $publicDir = Join-Path $SrcPath 'public'
    if (-not (Test-Path $publicDir)) {
        Write-Warn "Thư mục public/ không tồn tại - sẽ tạo mới."
        return @{ issues = @(); assetMap = @{} }
    }

    $issues = New-Object System.Collections.Generic.List[string]
    $assetMap = [ordered]@{
        vite_output    = @()
        static_css_js  = @()
        static_fonts   = @()
        static_images  = @()
        user_content   = @()
        duplicates     = @()
    }

    # 1. Kiểm tra vite config
    $viteConfigs = @('vite.config.ts', 'vite.config.js', 'vite.config.mjs', 'vite.config.cjs')
    $hasVite = $false
    foreach ($cfg in $viteConfigs) {
        if (Test-Path (Join-Path $SrcPath $cfg)) { $hasVite = $true; break }
    }

    if (-not $hasVite) {
        $issues.Add("Không tìm thấy vite.config.* - dự án có thể không dùng Vite.")
    }

    # 2. Kiểm tra public/build/ đã có chưa
    $buildDir = Join-Path $publicDir 'build'
    if (-not (Test-Path $buildDir)) {
        Write-Info "  public/build/ chưa tồn tại - sẽ chạy Vite build."
    }
    else {
        $buildFiles = Get-ChildItem -Path $buildDir -Recurse -File -ErrorAction SilentlyContinue
        $cssCount = ($buildFiles | Where-Object { $_.Extension -in @('.css', '.scss') }).Count
        $jsCount = ($buildFiles | Where-Object { $_.Extension -eq '.js' }).Count
        Write-Info "  public/build/ đã có: $cssCount CSS, $jsCount JS files"
    }

    # 3. Quét CSS/JS trong public/ (ngoài build/)
    $excludeNames = @('storage', 'uploads', 'userfiles', 'media', 'images', 'img', 'photos', 'avatars', 'build', 'bootstrap', 'node_modules')
    $staticCssJs = New-Object System.Collections.Generic.List[string]

    function Scan-Directory([string]$Dir, [int]$Depth) {
        if ($Depth -gt 5) { return }
        if (-not (Test-Path $Dir)) { return }
        $baseName = (Split-Path $Dir -Leaf).ToLowerInvariant()
        if ($excludeNames -contains $baseName) { return }

        $files = Get-ChildItem -Path $Dir -File -ErrorAction SilentlyContinue
        foreach ($f in $files) {
            if ($f.Extension -in @('.css', '.scss', '.sass', '.js', '.ts')) {
                $staticCssJs.Add($f.FullName)
            }
        }
        $subDirs = Get-ChildItem -Path $Dir -Directory -ErrorAction SilentlyContinue
        foreach ($sub in $subDirs) {
            Scan-Directory $sub.FullName ($Depth + 1)
        }
    }

    Scan-Directory $publicDir 0

    if ($staticCssJs.Count -gt 0) {
        Write-Info "  Tìm thấy $($staticCssJs.Count) file CSS/JS tĩnh trong public/ (ngoài build/):"
        $grouped = $staticCssJs | Group-Object { Split-Path (Split-Path $_ -Parent) -Leaf } | Select-Object -First 10
        foreach ($g in $grouped) {
            Write-Info "    - $($g.Name)/: $($g.Count) files"
        }
        if ($staticCssJs.Count -gt 30) {
            Write-Info "    ... và $($staticCssJs.Count - 30) files khác"
        }
    }

    # 4. Kiểm tra public/vendor/ trùng lặp
    $vendorDir = Join-Path $publicDir 'vendor'
    if (Test-Path $vendorDir) {
        $vendorFiles = Get-ChildItem -Path $vendorDir -Recurse -File -ErrorAction SilentlyContinue
        $frontendDir = Join-Path $publicDir 'frontend'
        if (Test-Path $frontendDir) {
            $frontendFiles = Get-ChildItem -Path $frontendDir -Recurse -File -ErrorAction SilentlyContinue
            if ($vendorFiles.Count -gt 0 -and $frontendFiles.Count -gt 0) {
                $issues.Add("public/vendor/ và public/frontend/ có thể trùng lặp nhau ($($vendorFiles.Count) vs $($frontendFiles.Count) files). Cân nhắc optimise.")
            }
        }
    }

    # 5. Kiểm tra userfiles/uploads
    $userContentDirs = @('userfiles', 'uploads', 'image-cache')
    foreach ($d in $userContentDirs) {
        $path = Join-Path $publicDir $d
        if (Test-Path $path) {
            $count = (Get-ChildItem -Path $path -Recurse -File -ErrorAction SilentlyContinue).Count
            if ($count -gt 0) {
                $assetMap.user_content += "$d/ ($count files)"
            }
        }
    }

    # 6. Kiểm tra resources/ cho Vite input
    $resourcesDir = Join-Path $SrcPath 'resources'
    if (Test-Path $resourcesDir) {
        $cssDir = Join-Path $resourcesDir 'css'
        $jsDir = Join-Path $resourcesDir 'js'
        $resourcesCss = if (Test-Path $cssDir) { (Get-ChildItem -Path $cssDir -File -Include '*.css','*.scss','*.sass' -ErrorAction SilentlyContinue).Count } else { 0 }
        $resourcesJs = if (Test-Path $jsDir) { (Get-ChildItem -Path $jsDir -File -Include '*.js','*.ts' -ErrorAction SilentlyContinue).Count } else { 0 }
        Write-Info "  resources/: $resourcesCss CSS/SCSS files, $resourcesJs JS/TS files"
    }

    # 7. Tóm tắt
    if ($issues.Count -gt 0) {
        Write-Warn "Phát hiện $($issues.Count) vấn đề tiềm ẩn:"
        foreach ($issue in $issues) {
            Write-Warn "  - $issue"
        }
    }
    else {
        Write-Ok "Phân tích asset: Không phát hiện vấn đề tiềm ẩn."
    }

    return @{ issues = $issues.ToArray(); assetMap = $assetMap }
}

# ============================================================
# TẠO FALLBACK COOKIE MECHANISM (auto_prepend_file)
# ============================================================
# Khi middleware injection thất bại, dùng PHP auto_prepend_file
# để set cookie trên MỌI request HTML. Đây là lớp phòng thủ
# dự phòng đảm bảo cookie luôn được set ngay cả khi middleware không
# được đăng ký.
function Create-FallbackCookieMechanism([string]$StagingPath, [string]$CookieName, [string]$CookieSecret, [string]$Target) {
    # Xác định vị trí đặt file cookie và .htaccess dựa trên target
    # shared-root: document root = project root -> .htaccess ở root
    # shared-public: document root = public/ -> .htaccess ở public/
    $isRootTarget = ($Target -eq 'shared-root')

    if ($isRootTarget) {
        $htaccessPath = Join-Path $StagingPath '.htaccess'
        $cookiePhpPath = Join-Path $StagingPath 'preview-cookie.php'
    }
    else {
        $htaccessPath = Join-Path $StagingPath 'public\.htaccess'
        $cookiePhpPath = Join-Path $StagingPath 'public\preview-cookie.php'
    }

    # Tạo file PHP set cookie
    $phpContent = @"
<?php
// Fallback cookie mechanism - tự động sinh bởi build tool.
// File này set cookie bảo vệ asset khi PreviewProtection middleware
// không thể được inject vào Kernel.php/bootstrap/app.php.
// Được gọi qua PHP auto_prepend_file directive trong .htaccess.
if (!isset($_COOKIE['$CookieName'])) {
    setcookie('$CookieName', '$CookieSecret', [
        'expires'  => time() + 86400,
        'path'     => '/',
        'secure'   => true,
        'httponly'  => true,
        'samesite' => 'None',
    ]);
    \$_COOKIE['$CookieName'] = '$CookieSecret';
}
"@
    [System.IO.File]::WriteAllText($cookiePhpPath, $phpContent, [System.Text.UTF8Encoding]::new($false))

    # Thêm auto_prepend_file vào .htaccess
    if (Test-Path $htaccessPath) {
        $content = Get-Content $htaccessPath -Raw

        # Chỉ thêm nếu chưa có
        if ($content -notmatch 'auto_prepend_file.*preview-cookie') {
            $phpValueLine = "    php_value auto_prepend_file " + (Split-Path $cookiePhpPath -Leaf)

            # Chèn vào trước </IfModule> cuối cùng hoặc cuối file
            if ($content -match '(?s)(.*)(</IfModule>\s*)$') {
                $content = $Matches[1] + $phpValueLine + "`r`n" + $Matches[2]
            }
            else {
                $content = $content + "`r`n" + $phpValueLine + "`r`n"
            }
            [System.IO.File]::WriteAllText($htaccessPath, $content, [System.Text.UTF8Encoding]::new($false))
            Write-Ok "Đã thêm auto_prepend_file vào $(Split-Path $htaccessPath -Leaf) (fallback cookie)."
        }

        # Thêm rule cho phép preview-cookie.php (tránh bị chặn bởi cookie-guard)
        $content = Get-Content $htaccessPath -Raw
        if ($content -notmatch 'preview-cookie\.php') {
            $cookieFileName = Split-Path $cookiePhpPath -Leaf
            $cookieRule = @"

# Fallback cookie - cho phép file $cookieFileName
RewriteCond %{REQUEST_URI} ^/$cookieFileName$
RewriteRule ^ - [L]
"@
            # Chèn sau RewriteEngine On
            if ($content -match '(RewriteEngine On)') {
                $content = $content.Replace($Matches[0], $Matches[0] + $cookieRule)
            }
            else {
                $content = $cookieRule + "`r`n" + $content
            }
            [System.IO.File]::WriteAllText($htaccessPath, $content, [System.Text.UTF8Encoding]::new($false))
        }
    }
    else {
        # Tạo mới .htaccess nếu chưa có
        $newHtaccess = @"
RewriteEngine On

# Fallback cookie - cho phép file $(Split-Path $cookiePhpPath -Leaf)
RewriteCond %{REQUEST_URI} ^/$(Split-Path $cookiePhpPath -Leaf)$
RewriteRule ^ - [L]

php_value auto_prepend_file $(Split-Path $cookiePhpPath -Leaf)
"@
        [System.IO.File]::WriteAllText($htaccessPath, $newHtaccess, [System.Text.UTF8Encoding]::new($false))
        Write-Ok "Đã tạo .htaccess mới với fallback cookie mechanism."
    }

    Write-Ok "Đã tạo fallback cookie mechanism (preview-cookie.php + auto_prepend_file)."
}

# ============================================================
# KHỐI BẢO VỆ ASSET TĨNH (CSS/JS/ẢNH) - KHÔNG SỬA SOURCE LARAVEL
# ============================================================
# Nguyên lý: mỗi lần build sinh ra 1 "khoá phiên xem" (cookie key) ngẫu nhiên.
# - File .htaccess đặt thẳng vào public/build và public/frontend/resources
#   sẽ chặn mọi request KHÔNG mang đúng cookie này (trả 403 trống).
# - Trang HTML chính (qua middleware PreviewProtection có sẵn) sẽ tự set
#   cookie này ngay sau khi trang load thành công trong trình duyệt.
# - Hệ quả: khách hàng mở link xem bình thường (mọi tab, mọi lúc trong
#   phiên) đều load được đầy đủ. Người lấy URL asset ra ngoài (curl, tool
#   tải hàng loạt, share link asset cho người chưa từng vào trang, hoặc
#   mở Incognito/xoá cookie rồi dán URL) sẽ luôn nhận 403 trống.
# Không cần Laravel route mới, không cần sửa controller/model nào của
# source gốc - toàn bộ logic nằm trong file .htaccess (Apache đọc trực
# tiếp, đứng trước Laravel) và 1 đoạn JS nhỏ chèn vào response HTML.

function New-PreviewCookieSecret {
    # Sinh khoá ngẫu nhiên 32 byte, encode hex để an toàn khi nhúng vào
    # .htaccess (tránh ký tự đặc biệt gây lỗi cú pháp RewriteCond).
    $bytes = New-Object byte[] 32
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
    $hex = ($bytes | ForEach-Object { $_.ToString('x2') }) -join ''
    return $hex
}

function Write-AssetGuardHtaccess([string]$TargetDir, [string]$CookieName, [string]$CookieSecret) {
    # Tạo .htaccess CHỈ trong thư mục asset (không phải root), nên không
    # ảnh hưởng tới rewrite chính của Laravel. Logic:
    #   1. Nếu thiếu cookie -> 403 ngay (request trực tiếp, curl, crawler).
    #   2. Nếu có cookie nhưng SAI giá trị -> 403 (cookie giả/đoán mò).
    #   3. Nếu đúng cookie -> cho qua, Apache serve file tĩnh như bình thường.
    # Không check Referer/User-Agent để tránh chặn nhầm khách thật mở tab
    # mới hoặc share link trong cùng phiên trình duyệt (đã có cookie).
    if (-not (Test-Path $TargetDir)) { return }

    $escapedSecret = [Regex]::Escape($CookieSecret)
    $content = @"
# Tự động sinh bởi build tool - chặn truy cập trực tiếp asset build.
# Chỉ cho phép khi có cookie phiên xem hợp lệ được set bởi middleware.
<IfModule mod_rewrite.c>
    RewriteEngine On

    # QUAN TRỌNG: Cho phép tất cả file ảnh/media truy cập tự do
    # (userfiles, img, images là ảnh nội dung trang, không phải code)
    # Chỉ chặn file .css, .js, .ts, .map, .woff, .woff2, .ttf, .eot
    # [NC] BẮT BUỘC: một số dự án export ảnh với đuôi viết HOA (.PNG, .JPG...)
    # Nếu thiếu cờ này, ảnh đuôi hoa sẽ rơi xuống rule cookie-guard bên dưới
    # và bị 403 dù là ảnh hợp lệ -> đây từng là nguyên nhân "mất ảnh".
    RewriteRule \.(png|jpe?g|gif|webp|avif|svg|ico|bmp|mp4|webm|mp3|pdf)$ - [NC,L]

    # Cho phép nếu có đúng cookie phiên xem
    RewriteCond %{HTTP_COOKIE} ${CookieName}=${escapedSecret} [NC]
    RewriteRule ^ - [L]

    # Thiếu cookie / sai cookie -> 403 (áp dụng cho css/js/font)
    RewriteRule ^ - [F,L]
</IfModule>

Options -Indexes
<Files ".htaccess">
    Require all denied
</Files>
"@
    [System.IO.File]::WriteAllText((Join-Path $TargetDir '.htaccess'), $content, [System.Text.UTF8Encoding]::new($false))
}

function Get-ViteOutDir([string]$SrcPath) {
    # Đọc vite.config.{js,ts,mjs,cjs} tìm build.outDir tuỳ chỉnh.
    # Trả về đường dẫn relative (vd "public\assets") hoặc $null nếu
    # không tìm thấy / không phải dự án Vite / dùng default.
    # LƯU Ý: không giả định outDir luôn có tiền tố "public/" - nhiều dự
    # án cấu hình outDir tương đối theo root khác (vd resources/), việc
    # map cứng "public/..." trước đây khiến các dự án này bị bỏ sót
    # hoàn toàn không có thư mục nào được bảo vệ / phát hiện đúng.
    $viteConfigs = @('vite.config.ts', 'vite.config.js', 'vite.config.mjs', 'vite.config.cjs')
    foreach ($cfg in $viteConfigs) {
        $cfgPath = Join-Path $SrcPath $cfg
        if (Test-Path $cfgPath) {
            $content = Get-Content $cfgPath -Raw -ErrorAction SilentlyContinue
            if ($content -match 'outDir\s*:\s*[''"]([^''"]+)[''"]') {
                $found = $Matches[1].Trim('/').Trim([char]92)
                $found = $found -replace '/', [string][char]92
                return $found
            }
            # Tìm thấy file config Vite nhưng không có outDir custom ->
            # dùng default chuẩn của laravel-vite-plugin là public/build.
            return 'public\build'
        }
    }
    return $null
}

function Find-AssetDirectoriesByScan([string]$PublicDir) {
    # Fallback: quét public/ tìm mọi thư mục CHỨA TRỰC TIẾP file .css
    # hoặc .js (không đệ quy vào storage/uploads/userfiles/media - đây
    # là các tên thư mục ảnh/upload nội dung phổ biến, không phải code).
    # Dùng cho dự án không có Vite (Webpack, Mix, asset tĩnh thủ công...).
    $excludeNames = @('storage', 'uploads', 'userfiles', 'media', 'images', 'img', 'photos', 'avatars')
    $results = New-Object System.Collections.Generic.List[string]

    function Test-HasDirectCssJs([string]$Dir) {
        $files = Get-ChildItem -Path $Dir -File -ErrorAction SilentlyContinue
        return ($files | Where-Object { $_.Extension -in @('.css', '.js') } | Select-Object -First 1) -ne $null
    }

    function Walk-Dir([string]$Dir, [int]$Depth) {
        if ($Depth -gt 6) { return }
        if (-not (Test-Path $Dir)) { return }

        $baseName = (Split-Path $Dir -Leaf).ToLowerInvariant()
        if ((Test-HasDirectCssJs $Dir) -and ($excludeNames -notcontains $baseName)) {
            $results.Add($Dir)
        }

        $subDirs = Get-ChildItem -Path $Dir -Directory -ErrorAction SilentlyContinue |
        Where-Object { $excludeNames -notcontains $_.Name.ToLowerInvariant() }
        foreach ($sub in $subDirs) {
            Walk-Dir $sub.FullName ($Depth + 1)
        }
    }

    Walk-Dir $PublicDir 0
    return $results
}

function Merge-NestedDirectories([string[]]$Dirs) {
    # Gộp thư mục con vào thư mục cha gần nhất đã có trong danh sách,
    # để giảm số lượng file .htaccess cần tạo (Apache kế thừa .htaccess
    # từ thư mục cha xuống mọi thư mục con bên trong tự động).
    $sorted = $Dirs | Sort-Object Length
    $result = New-Object System.Collections.Generic.List[string]

    foreach ($dir in $sorted) {
        $isChildOfExisting = $false
        foreach ($parent in $result) {
            if ($dir.StartsWith($parent + [IO.Path]::DirectorySeparatorChar) -or $dir.StartsWith($parent + '/')) {
                $isChildOfExisting = $true
                break
            }
        }
        if (-not $isChildOfExisting) {
            $result.Add($dir)
        }
    }
    return $result
}

function Find-AssetDirectories([string]$SrcPath, [string]$StagingPath) {
    # Hàm tổng quát phát hiện thư mục chứa asset cần bảo vệ, áp dụng
    # được cho MỌI dự án Laravel (không chỉ riêng 1 cấu trúc cố định):
    #   Bước 1: ưu tiên đọc vite.config.* lấy build.outDir thực tế.
    #   Bước 2: nếu không có Vite hoặc không tìm thấy -> quét public/
    #           tìm mọi thư mục chứa trực tiếp .css/.js.
    #   Bước 3: gộp thư mục con vào thư mục cha để giảm số .htaccess.
    $publicDir = Join-Path $StagingPath 'public'
    $candidates = New-Object System.Collections.Generic.List[string]

    $viteOutDir = Get-ViteOutDir $SrcPath
    if ($viteOutDir) {
        $resolvedPath = $null

        if ($viteOutDir -match '^public[\\/]') {
            # outDir đã nằm sẵn trong public/ (trường hợp phổ biến nhất,
            # mặc định của laravel-vite-plugin) -> map trực tiếp.
            $relativeToPublic = $viteOutDir -replace '^public[\\/]', ''
            $resolvedPath = Join-Path $publicDir $relativeToPublic
        }
        else {
            # outDir KHÔNG có tiền tố "public/" - một số dự án cấu hình
            # root khác hoặc outDir tương đối theo cách khác. Thử 2 cách:
            #  a) coi outDir tương đối theo gốc project (SrcPath)
            #  b) coi outDir tương đối theo chính public/
            # rồi chỉ chấp nhận nếu đường dẫn thật sự nằm TRONG public/,
            # vì chỉ asset trong public/ mới được Laravel/Apache serve.
            $tryFromRoot = Join-Path $SrcPath $viteOutDir
            $tryFromPublic = Join-Path $publicDir $viteOutDir

            $fullPublic = $null
            if (Test-Path $publicDir) {
                $fullPublic = (Resolve-Path $publicDir -ErrorAction SilentlyContinue).Path
            }

            if (Test-Path $tryFromRoot) {
                $fullTry = (Resolve-Path $tryFromRoot -ErrorAction SilentlyContinue).Path
                if ($fullPublic -and $fullTry -and $fullTry.StartsWith($fullPublic, [StringComparison]::OrdinalIgnoreCase)) {
                    $resolvedPath = $fullTry
                }
            }
            if (-not $resolvedPath -and (Test-Path $tryFromPublic)) {
                $resolvedPath = $tryFromPublic
            }

            if (-not $resolvedPath) {
                Write-Warn "Vite outDir '$viteOutDir' không xác định được bên trong public/ - bỏ qua cookie-guard cho đường dẫn này (sẽ vẫn được dò tiếp bằng quét thủ công bên dưới)."
            }
        }

        if ($resolvedPath -and (Test-Path $resolvedPath)) {
            $candidates.Add($resolvedPath)
            Write-Info "Phát hiện Vite build.outDir: $viteOutDir -> $resolvedPath"
        }
    }

    # Luôn quét thêm fallback để bắt cả asset tĩnh KHÔNG qua Vite (vd
    # thư viện jQuery/Bootstrap đặt sẵn trong public/, hoặc dự án không
    # dùng Vite mà dùng Webpack/Mix/thủ công), và cũng để bắt các thư
    # mục asset khác mà bước đọc outDir phía trên không xác định được.
    $scanned = Find-AssetDirectoriesByScan $publicDir
    foreach ($dir in $scanned) {
        if ($candidates -notcontains $dir) { $candidates.Add($dir) }
    }

    if ($candidates.Count -eq 0) { return @() }
    return (Merge-NestedDirectories $candidates.ToArray())
}

function Protect-StaticAssetFolders([string]$SrcPath, [string]$StagingPath, [string]$CookieName, [string]$CookieSecret) {
    # Tổng quát hoá: tự động phát hiện MỌI thư mục chứa asset (CSS/JS)
    # trong public/, không hard-code theo 1 cấu trúc dự án cụ thể nào.
    # Hoạt động đúng với: Laravel Vite mặc định, Vite custom outDir,
    # Laravel Mix, asset tĩnh thủ công, hoặc kết hợp nhiều kiểu cùng lúc.
    $guardTargets = Find-AssetDirectories $SrcPath $StagingPath

    $protectedCount = 0
    foreach ($dir in $guardTargets) {
        Write-AssetGuardHtaccess $dir $CookieName $CookieSecret
        $protectedCount++
        Write-Info "  -> $dir"
    }

    if ($protectedCount -eq 0) {
        Write-Warn "Không tìm thấy thư mục asset (CSS/JS) nào trong public/ để bảo vệ. Kiểm tra lại cấu trúc project."
    }
    else {
        Write-Ok "Đã khoá $protectedCount thư mục asset bằng cookie-guard .htaccess (tự động phát hiện)."
    }

    return $guardTargets
}

function New-LaravelAppKey {
    $bytes = New-Object byte[] 32
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
    return 'base64:' + [Convert]::ToBase64String($bytes)
}

function Read-EnvValue([string]$EnvText, [string]$Key) {
    $escaped = [Regex]::Escape($Key)
    $m = [Regex]::Match($EnvText, "(?m)^$escaped=(.*)$")
    if ($m.Success) { return $m.Groups[1].Value.Trim() }
    return ''
}

function Set-EnvValue([string]$EnvText, [string]$Key, [string]$Value) {
    if ($null -eq $EnvText) { $EnvText = '' }
    $Value = ($Value -replace "`r", '') -replace "`n", ''
    $escaped = [Regex]::Escape($Key)
    if ($EnvText -match "(?m)^$escaped=") {
        $replacement = "$Key=" + ($Value -replace '\$', '$$$$')
        return [Regex]::Replace($EnvText, "(?m)^$escaped=.*$", $replacement)
    }
    if ($EnvText.Length -gt 0 -and -not $EnvText.EndsWith("`n")) { $EnvText += "`r`n" }
    return $EnvText + "$Key=$Value`r`n"
}

function Create-DeployEnv([string]$SrcPath, [string]$StagingPath, [string]$ResolvedAppUrl, [string]$CookieName, [string]$CookieSecret) {
    $srcEnvPath = Join-Path $SrcPath '.env'
    $env = ''
    if (Test-Path $srcEnvPath) {
        $env = Get-Content $srcEnvPath -Raw
    }
    else {
        $env = @"
APP_NAME=Laravel
APP_ENV=production
APP_KEY=
APP_DEBUG=false
APP_URL=http://localhost

LOG_CHANNEL=stack
LOG_DEPRECATIONS_CHANNEL=null
LOG_LEVEL=debug

DB_CONNECTION=mysql
DB_HOST=localhost
DB_PORT=3306
DB_DATABASE=
DB_USERNAME=
DB_PASSWORD=
CACHE_DRIVER=file
SESSION_DRIVER=file
QUEUE_CONNECTION=sync
"@
    }

    $appKey = Read-EnvValue $env 'APP_KEY'
    if (-not $appKey) { $appKey = New-LaravelAppKey }

    $env = Set-EnvValue $env 'APP_ENV' 'production'
    $env = Set-EnvValue $env 'APP_DEBUG' 'false'
    $env = Set-EnvValue $env 'DEBUGBAR_ENABLED' 'false'
    $env = Set-EnvValue $env 'TELESCOPE_ENABLED' 'false'
    $env = Set-EnvValue $env 'CLOCKWORK_ENABLE' 'false'
    $env = Set-EnvValue $env 'APP_KEY' $appKey
    if ($ResolvedAppUrl) { $env = Set-EnvValue $env 'APP_URL' $ResolvedAppUrl }
    $env = Set-EnvValue $env 'LOG_CHANNEL' 'stack'
    $env = Set-EnvValue $env 'LOG_LEVEL' 'debug'
    $env = Set-EnvValue $env 'CACHE_DRIVER' 'file'
    $env = Set-EnvValue $env 'SESSION_DRIVER' 'file'
    $env = Set-EnvValue $env 'QUEUE_CONNECTION' 'sync'
    $env = Set-EnvValue $env 'PREVIEW_PROTECTION_ENABLED' 'true'
    $previewDomain = 'https://localhost'
    if ($ResolvedAppUrl) { $previewDomain = $ResolvedAppUrl }
    $env = Set-EnvValue $env 'PREVIEW_SHOWCASE_DOMAIN' $previewDomain
    $env = Set-EnvValue $env 'PREVIEW_SECRET_KEY' 'preview-build-temp-key'
    # Khoá cookie bảo vệ asset - middleware đọc giá trị này để set cookie
    # đúng key/secret khớp với .htaccess đã sinh trong public/build và
    # public/frontend/resources.
    $env = Set-EnvValue $env 'PREVIEW_ASSET_COOKIE_NAME' $CookieName
    $env = Set-EnvValue $env 'PREVIEW_ASSET_COOKIE_SECRET' $CookieSecret

    [System.IO.File]::WriteAllText((Join-Path $StagingPath '.env'), $env, [System.Text.UTF8Encoding]::new($false))
    Write-Ok "Đã tạo .env production trong gói zip (kèm khoá cookie bảo vệ asset)."
}

function Ensure-StandardPublicHtaccess([string]$StagingPath) {
    $publicDir = Join-Path $StagingPath 'public'
    if (-not (Test-Path $publicDir)) { throw "Không tìm thấy thư mục public trong source Laravel." }

    $publicHtaccess = Join-Path $publicDir '.htaccess'
    if (-not (Test-Path $publicHtaccess)) {
        $content = @'
<IfModule mod_rewrite.c>
    <IfModule mod_negotiation.c>
        Options -MultiViews -Indexes
    </IfModule>

    RewriteEngine On

    RewriteCond %{HTTP:Authorization} .
    RewriteRule .* - [E=HTTP_AUTHORIZATION:%{HTTP:Authorization}]

    RewriteCond %{REQUEST_FILENAME} !-d
    RewriteCond %{REQUEST_URI} (.+)/$
    RewriteRule ^ %1 [L,R=301]

    RewriteCond %{REQUEST_FILENAME} !-d
    RewriteCond %{REQUEST_FILENAME} !-f
    RewriteRule ^ index.php [L]
</IfModule>
'@
        [System.IO.File]::WriteAllText($publicHtaccess, $content, [System.Text.UTF8Encoding]::new($false))
        Write-Ok "Đã tạo public/.htaccess chuẩn Laravel."
    }
    else {
        Write-Ok "public/.htaccess đã có sẵn."
    }
}

function Create-RootRewriteHtaccess([string]$StagingPath) {
    $rootHtaccess = @'
<IfModule mod_rewrite.c>
    <IfModule mod_negotiation.c>
        Options -MultiViews -Indexes
    </IfModule>

    RewriteEngine On

    # Điều hướng trang chủ vào thư mục public/
    RewriteRule ^$ public/ [L]

    # Tránh loop: Nếu request đã trỏ vào public/ thì dừng
    RewriteCond %{REQUEST_URI} ^/public/
    RewriteRule ^ - [L]

    # Nếu file hoặc thư mục tồn tại trong public/, rewrite và dừng (tránh loop CSS/JS trên LiteSpeed/cPanel)
    RewriteCond %{DOCUMENT_ROOT}/public/$1 -f [OR]
    RewriteCond %{DOCUMENT_ROOT}/public/$1 -d
    RewriteRule ^(.*)$ public/$1 [L]

    # Các request còn lại (Laravel routes) chuyển vào public/
    RewriteCond %{REQUEST_FILENAME} !-f
    RewriteCond %{REQUEST_FILENAME} !-d
    RewriteRule ^(.*)$ public/$1 [L]
</IfModule>

# Tối ưu hóa cấu hình tài nguyên PHP cho Shared Hosting (tránh treo/nghẽn server)
<IfModule mod_php7.c>
    php_value memory_limit 512M
    php_value max_execution_time 300
</IfModule>
<IfModule mod_php.c>
    php_value memory_limit 512M
    php_value max_execution_time 300
</IfModule>

<IfModule mod_headers.c>
    Header always set X-Robots-Tag "noindex, nofollow, noarchive"
    Header always set X-Content-Type-Options "nosniff"
    Header always unset X-Powered-By
</IfModule>
'@
    [System.IO.File]::WriteAllText((Join-Path $StagingPath '.htaccess'), $rootHtaccess, [System.Text.UTF8Encoding]::new($false))
    Write-Ok "Đã tạo .htaccess root rewrite vào /public cho shared hosting."
}

function Write-PreviewConfigFile([string]$StagingPath, [string]$CookieName, [string[]]$AllowedDomains) {
    # config/preview.php đọc giá trị từ .env (đã ghi ở Create-DeployEnv) và
    # danh sách domain iframe truyền trực tiếp từ tham số build, không cần
    # người dùng tự sửa gì trong source Laravel.
    $configDir = Join-Path $StagingPath 'config'
    New-Item -ItemType Directory -Path $configDir -Force | Out-Null

    $domainsPhpArray = '[]'
    if ($AllowedDomains -and $AllowedDomains.Count -gt 0) {
        $escapedDomains = $AllowedDomains | ForEach-Object { "'" + ($_ -replace "'", "\'") + "'" }
        $domainsPhpArray = '[' + ($escapedDomains -join ', ') + ']'
    }

    $configContent = @"
<?php

return [
    'enabled' => filter_var(env('PREVIEW_PROTECTION_ENABLED', true), FILTER_VALIDATE_BOOLEAN),
    'asset_cookie_name' => env('PREVIEW_ASSET_COOKIE_NAME', '$CookieName'),
    'asset_cookie_secret' => env('PREVIEW_ASSET_COOKIE_SECRET', ''),
    // Danh sách domain/subdomain được phép nhúng iframe trang demo này.
    // Sinh tự động lúc build từ tham số -AllowedIframeDomains, không cần
    // chỉnh sửa tay. Domain ngoài danh sách bị trình duyệt tự chặn nhúng
    // iframe (Content-Security-Policy: frame-ancestors).
    'allowed_iframe_domains' => $domainsPhpArray,
];
"@
    [System.IO.File]::WriteAllText((Join-Path $configDir 'preview.php'), $configContent, [System.Text.UTF8Encoding]::new($false))
}

function Write-PreviewMiddlewareFile([string]$StagingPath) {
    $mwDir = Join-Path $StagingPath 'app\Http\Middleware'
    New-Item -ItemType Directory -Path $mwDir -Force | Out-Null

    $middlewareContent = @'
<?php

namespace App\Http\Middleware;

use Closure;
use Illuminate\Http\Request;
use Symfony\Component\HttpFoundation\Response;

class PreviewProtection
{
    public function handle(Request $request, Closure $next): Response
    {
        // Tự tạo symlink storage nếu thiếu (giữ nguyên hành vi cũ, không
        // ảnh hưởng tới logic bảo vệ).
        if (!file_exists(public_path('storage'))) {
            try {
                \Illuminate\Support\Facades\Artisan::call('storage:link');
            } catch (\Exception $e) {
            }
        }

        $response = $next($request);

        if (!config('preview.enabled', true)) {
            return $response;
        }

        // ============================================================
        // BƯỚC 1: CHẶN NHÚNG IFRAME TỪ DOMAIN LẠ (Content-Security-Policy)
        // ============================================================
        // Chỉ những domain trong danh sách trắng (PREVIEW_ALLOWED_IFRAME_DOMAINS)
        // mới được phép đặt trang này trong <iframe>. Domain khác bị trình
        // duyệt tự chặn ngay từ khi tải HTML - không cần xử lý gì thêm,
        // và do đó không bao giờ có cơ hội chạm tới bước tải CSS/JS/ảnh.
        $allowedDomains = config('preview.allowed_iframe_domains', []);
        $frameAncestors = "'self'";
        if (!empty($allowedDomains)) {
            $frameAncestors .= ' ' . implode(' ', $allowedDomains);
        }
        $response->headers->set('Content-Security-Policy', "frame-ancestors {$frameAncestors}");

        // ============================================================
        // BƯỚC 2: SET COOKIE BẢO VỆ ASSET TĨNH (CSS/JS/ẢNH)
        // ============================================================
        // QUAN TRỌNG: cookie này PHẢI là raw value (không qua Laravel
        // EncryptCookies) vì .htaccess so sánh trực tiếp với hex secret.
        // Nếu để Laravel encrypt, browser nhận chuỗi eyJpdi... thay vì
        // hex gốc -> .htaccess không bao giờ khớp -> luôn 403.
        //
        // Cách bypass EncryptCookies: set raw Set-Cookie header thủ công
        // thay vì dùng setCookie() (setCookie() đi qua EncryptCookies
        // middleware, sẽ bị encrypt thành eyJpdi... trước khi gửi đi).
        $cookieName = config('preview.asset_cookie_name');
        $cookieSecret = config('preview.asset_cookie_secret');
        if ($cookieName && $cookieSecret) {
            // Ghi thẳng Set-Cookie header để bypass EncryptCookies.
            // SameSite=None;Secure bắt buộc cho iframe cross-domain.
            $expires = gmdate('D, d M Y H:i:s T', time() + 86400);
            $rawCookieHeader = sprintf(
                '%s=%s; Path=/; Expires=%s; SameSite=None; Secure; HttpOnly',
                $cookieName,
                rawurlencode($cookieSecret),
                $expires
            );
            $response->headers->set('Set-Cookie', $rawCookieHeader, false);
        }

        $contentType = $response->headers->get('Content-Type', '');
        if (stripos($contentType, 'text/html') === false) {
            return $response;
        }

        $html = $response->getContent();
        if (!$html) {
            return $response;
        }

        // ============================================================
        // BƯỚC 3: CHỈ ENCODE <HEAD> - ẨN LINK CSS/JS/FONT/META
        // ============================================================
        // Lý do chỉ encode HEAD thay vì cả body:
        // - <head> chứa link stylesheet, script src, meta - đây là thứ
        //   cần ẩn để người xem source không biết đường dẫn asset thật.
        // - Body HTML (text/class/structure) không phải tài sản cần bảo
        //   vệ - người có được HTML body thuần cũng không làm được gì vì
        //   không tải được CSS/JS/ảnh nếu thiếu cookie (Bước 2).
        // - Encode toàn bộ body (có thể 500KB+) gây lỗi atob() trên
        //   browser với trang nặng, và làm tăng response size gấp đôi.
        // Kết quả: <head> bị ẩn (link asset không lộ), <body> hiển thị
        // nguyên (không ảnh hưởng bảo mật vì asset vẫn bị cookie-guard
        // chặn), trang load bình thường không bị trắng.
        $html = preg_replace('/<!--(?!\[if\s)[\s\S]*?-->/m', '', $html);

        $headContent = '';
        $bodyContent = '';
        $bodyAttrs   = '';

        if (preg_match('/<head[^>]*>(.*)<\/head>/si', $html, $headMatch)) {
            $headContent = $headMatch[1];
        }
        if (preg_match('/<body([^>]*)>(.*)<\/body>/si', $html, $bodyMatch)) {
            $bodyAttrs   = $bodyMatch[1];
            $bodyContent = $bodyMatch[2];
        }

        // Nếu không tách được head (HTML không đúng cấu trúc chuẩn) ->
        // trả thẳng response gốc, không làm gì thêm (fail-open an toàn
        // hơn fail-closed ở đây vì cookie-guard vẫn còn hoạt động).
        if ($headContent === '') {
            return $response;
        }

        // Chỉ encode HEAD (~5-10KB), body để nguyên tránh lỗi atob.
        $encodedHead   = base64_encode($headContent);
        $decoderScript = $this->buildHeadDecoderScript($encodedHead);

        // Cấu trúc trang được bảo vệ:
        // - <head> placeholder tối thiểu (không có link asset nào lộ)
        // - <body> giữ nguyên nội dung gốc (text/class/structure)
        // - Script nhỏ decode <head> thật rồi replace head placeholder
        // DevTools detection dùng PHP nowdoc (<<<'JS') để tránh hoàn toàn
        // conflict với single quote trong JS ('constructor', 'debugger'...).
        // Nowdoc không interpolate biến PHP, không escape gì cả - an toàn.
        $protectedHtml = '<!DOCTYPE html><html>'
            . '<head><meta charset="utf-8"><title>Loading...</title>'
            . $decoderScript
            . '</head>'
            . '<body' . $bodyAttrs . '>'
            . $bodyContent
            . '</body></html>';

        $response->setContent($protectedHtml);
        $response->headers->set('X-Robots-Tag', 'noindex, nofollow, noarchive');
        $response->headers->set('X-Content-Type-Options', 'nosniff');
        $response->headers->set('Referrer-Policy', 'no-referrer');
        $response->headers->set('Cache-Control', 'no-store, no-cache, must-revalidate');
        $response->headers->remove('X-Powered-By');

        return $response;
    }

    /**
     * Trang trắng tuyệt đối dùng khi HTML không parse được.
     */
    private function blankPage(): string
    {
        return '<!DOCTYPE html><html><head><meta charset="utf-8"></head><body></body></html>';
    }

    /**
     * Script giải mã CHỈ phần <head> (link CSS/JS/font/meta).
     * Body HTML để nguyên - không encode để tránh lỗi atob() với trang
     * nặng (500KB+) và tránh tăng response size gấp đôi không cần thiết.
     * Asset thật (CSS/JS/ảnh) vẫn được bảo vệ bởi cookie-guard .htaccess
     * độc lập, không phụ thuộc vào việc có encode body hay không.
     *
     * Script đặt trong <head> placeholder (chạy trước body parse) để
     * CSS/JS/font được inject vào đúng thứ tự, tránh FOUC.
     */
    private function buildHeadDecoderScript(string $encodedHead): string
    {
        $headJson = json_encode($encodedHead, JSON_HEX_TAG | JSON_UNESCAPED_UNICODE);

        // DevTools detection dùng kỹ thuật "debugger statement timing":
        // - Khi DevTools KHÔNG mở: dòng debugger; gần như no-op (~0-2ms)
        // - Khi DevTools ĐANG mở: dòng debugger; thực sự PAUSE thực thi
        //   (giống đặt breakpoint) -> thời gian đo được lớn bất thường
        // Đây là kỹ thuật đáng tin nhất vì dựa vào hành vi thật của V8
        // engine, không phụ thuộc window size (vốn không hoạt động trên
        // Brave như đã xác nhận qua thực nghiệm).
        //
        // Đo 3 lần liên tiếp, chỉ kết luận "có DevTools" khi CẢ 3 LẦN
        // đều vượt ngưỡng -> giảm false-positive do CPU spike ngẫu nhiên.
        //
        // Dùng String.fromCharCode để build từ khoá 'debugger'/'constructor'
        // nhằm tránh lỗi PHP quote-escape (đã gặp lỗi này trước đây khi
        // viết trực tiếp ['constructor']('debugger') trong PHP string).
        return <<<HTML
<script>
(function () {
    var _h = {$headJson};

    function _inject() {
        try {
            var h = decodeURIComponent(escape(atob(_h)));
            var dp = new DOMParser();
            var doc = dp.parseFromString('<html><head>' + h + '</head></html>', 'text/html');
            while (document.head.lastChild) {
                if (document.head.lastChild.tagName === 'SCRIPT') break;
                document.head.removeChild(document.head.lastChild);
            }
            var nodes = Array.prototype.slice.call(doc.head.childNodes);
            for (var i = 0; i < nodes.length; i++) {
                var node = nodes[i];
                if (node.nodeType === 1 && node.tagName === 'SCRIPT') {
                    var s = document.createElement('script');
                    for (var j = 0; j < node.attributes.length; j++) {
                        s.setAttribute(node.attributes[j].name, node.attributes[j].value);
                    }
                    s.textContent = node.textContent;
                    document.head.appendChild(s);
                } else {
                    document.head.appendChild(node);
                }
            }
        } catch (e) {}
    }

    function _destroy() {
        document.documentElement.innerHTML = '<head><meta charset="utf-8"></head><body></body>';
        document.cookie.split(';').forEach(function(c) {
            var n = c.trim().split('=')[0];
            if (n.indexOf('pv_guard') === 0) {
                document.cookie = n + '=;expires=Thu, 01 Jan 1970 00:00:00 GMT;path=/';
            }
        });
    }

    // Đo thời gian thực thi debugger statement - dùng Function constructor
    // động để tránh static analysis tìm thấy từ khoá 'debugger' dễ dàng,
    // đồng thời tránh lỗi PHP escape quote.
    var _ctorKey = String.fromCharCode(99,111,110,115,116,114,117,99,116,111,114);
    var _dbgKey  = String.fromCharCode(100,101,98,117,103,103,101,114);
    function _measure() {
        var t0 = performance.now();
        (function(){})[_ctorKey](_dbgKey)();
        return performance.now() - t0;
    }

    // Đo 3 lần, cách nhau 150ms, chỉ kết luận DevTools mở khi CẢ 3 LẦN
    // đều > 60ms (ngưỡng an toàn, tránh false-positive do máy yếu/CPU bận).
    function _checkSeries(onResult) {
        var samples = [];
        function step() {
            samples.push(_measure());
            if (samples.length < 3) {
                setTimeout(step, 150);
            } else {
                var allSlow = samples.every(function(t) { return t > 60; });
                onResult(allSlow);
            }
        }
        step();
    }

    // BƯỚC 1: check DevTools TRƯỚC khi inject head thật.
    _checkSeries(function(isOpen) {
        if (isOpen) {
            // DevTools đang mở ngay từ đầu -> không inject gì cả.
            return;
        }
        _inject();

        // BƯỚC 2: sau khi inject, tiếp tục monitor định kỳ mỗi 4s.
        // Nếu mở DevTools SAU KHI trang đã load -> destroy.
        function _monitor() {
            _checkSeries(function(isOpenNow) {
                if (isOpenNow) {
                    _destroy();
                    return;
                }
                setTimeout(_monitor, 4000);
            });
        }
        setTimeout(_monitor, 4000);
    });

    // Chặn phím tắt mở DevTools (lớp phụ, không phải lớp chính).
    document.addEventListener('contextmenu', function(v) { v.preventDefault(); }, true);
    document.addEventListener('keydown', function(v) {
        var b = v.key === 'F12'
            || (v.ctrlKey && v.shiftKey && /^[iIjJcC]/.test(v.key))
            || (v.ctrlKey && /^[uUsS]/.test(v.key));
        if (b) { v.preventDefault(); v.stopImmediatePropagation(); return false; }
    }, true);
})();
</script>
HTML;
    }
}
'@
    [System.IO.File]::WriteAllText((Join-Path $mwDir 'PreviewProtection.php'), $middlewareContent, [System.Text.UTF8Encoding]::new($false))
    Write-Ok "Đã tạo PreviewProtection middleware (fail-closed) trong staging."
}

function Inject-PreviewMiddleware([string]$StagingPath) {
    # ============================================================
    # LỖI GỐC RỄ ĐÃ SỬA: "mất CSS/ảnh khi chạy thực tế ở HẦU HẾT dự án"
    # ============================================================
    # Trả về $true nếu inject thành công, $false nếu thất bại.
    # Caller dùng kết quả này để quyết định có đặt .htaccess cookie-guard
    # hay không (nếu inject thất bại mà vẫn đặt .htaccess -> CSS/JS bị
    # 403 vĩnh viễn vì không có middleware set cookie).
    $kernelPath = Join-Path $StagingPath 'app\Http\Kernel.php'
    $bootstrapApp = Join-Path $StagingPath 'bootstrap\app.php'

    if (Test-Path $kernelPath) {
        $content = Get-Content $kernelPath -Raw
        if ($content -match 'PreviewProtection') {
            Write-Ok "Kernel.php đã có PreviewProtection."
            return $true
        }

        # Thử nhiều pattern khác nhau để tìm nhóm 'web'
        $webPatterns = @(
            "('web'\s*=>\s*\[)",
            '("web"\s*=>\s*\[)',
            "(['" + '"' + "web['" + '"' + "]\s*=>\s*\[)",
            "(web['" + '"' + "]\s*=>\s*\[)"
        )
        $injected = $false
        foreach ($pattern in $webPatterns) {
            if ($content -match $pattern) {
                $content = [Regex]::Replace($content, $pattern, "`$1`r`n            \App\Http\Middleware\PreviewProtection::class,", 1)
                [System.IO.File]::WriteAllText($kernelPath, $content, [System.Text.UTF8Encoding]::new($false))
                Write-Ok "Đã inject middleware (prepend, lớp ngoài cùng) vào app/Http/Kernel.php."
                $injected = $true
                break
            }
        }

        if (-not $injected) {
            # Fallback: thử append vào cuối mảng $middleware (không phải $middlewareGroups)
            $middlewarePattern = '(protected\s+\$middleware\s*=\s*\[)'
            if ($content -match $middlewarePattern) {
                $content = [Regex]::Replace($content, $middlewarePattern, "`$1`r`n            \App\Http\Middleware\PreviewProtection::class,")
                [System.IO.File]::WriteAllText($kernelPath, $content, [System.Text.UTF8Encoding]::new($false))
                Write-Ok "Đã inject middleware vào app/Http/Kernel.php (fallback: \$middleware array)."
                $injected = $true
            }
        }

        if ($injected) { return $true }
        Write-Warn "Không tìm thấy khai báo nhóm 'web' trong Kernel.php để prepend middleware."
    }

    if (Test-Path $bootstrapApp) {
        $content = Get-Content $bootstrapApp -Raw
        if ($content -match 'PreviewProtection') {
            Write-Ok "bootstrap/app.php đã có PreviewProtection."
            return $true
        }

        # Pattern 1: withMiddleware(function (...) { ... })
        $startMatch = [Regex]::Match($content, '->withMiddleware\s*\(\s*function\s*\([^\)]*\)\s*(?::\s*void\s*)?')
        $bracePos = -1
        if ($startMatch.Success) {
            $searchFrom = $startMatch.Index + $startMatch.Length
            $idx = $content.IndexOf('{', $searchFrom)
            if ($idx -ge 0) { $bracePos = $idx }
        }

        if ($bracePos -ge 0) {
            $insertAt = $bracePos + 1
            $snippet = "`r`n        `$middleware->web(prepend: [`r`n            \App\Http\Middleware\PreviewProtection::class,`r`n        ]);"
            $content = $content.Substring(0, $insertAt) + $snippet + $content.Substring($insertAt)
            [System.IO.File]::WriteAllText($bootstrapApp, $content, [System.Text.UTF8Encoding]::new($false))
            Write-Ok "Đã inject middleware (prepend, lớp ngoài cùng) vào bootstrap/app.php Laravel 11+."
            return $true
        }

        # Pattern 2: withMiddleware(function ($middleware) { ... }) - variant với type hint
        $startMatch2 = [Regex]::Match($content, '->withMiddleware\s*\(\s*(?:function|fn)\s*\(')
        if ($startMatch2.Success) {
            # Tìm dấu { mở đầu closure
            $searchFrom2 = $startMatch2.Index + $startMatch2.Length
            $braceIdx = $content.IndexOf('{', $searchFrom2)
            if ($braceIdx -ge 0) {
                # Tìm $middleware parameter name
                $paramMatch = [Regex]::Match($content.Substring($startMatch2.Index, $braceIdx - $startMatch2.Index), '\$(\w+)')
                $paramName = if ($paramMatch.Success) { $paramMatch.Groups[1].Value } else { 'middleware' }
                $insertAt2 = $braceIdx + 1
                $snippet2 = "`r`n        `$$paramName->web(prepend: [`r`n            \App\Http\Middleware\PreviewProtection::class,`r`n        ]);"
                $content2 = $content.Substring(0, $insertAt2) + $snippet2 + $content.Substring($insertAt2)
                [System.IO.File]::WriteAllText($bootstrapApp, $content2, [System.Text.UTF8Encoding]::new($false))
                Write-Ok "Đã inject middleware (prepend) vào bootstrap/app.php (pattern 2)."
                return $true
            }
        }

        # Pattern 3: ->withMiddleware(fn ($middleware) => ...) (arrow function)
        $arrowMatch = [Regex]::Match($content, '->withMiddleware\s*\(\s*fn\s*\(')
        if ($arrowMatch.Success) {
            $arrowBodyStart = $content.IndexOf('=>', $arrowMatch.Index)
            if ($arrowBodyStart -ge 0) {
                $arrowBrace = $content.IndexOf('{', $arrowBodyStart)
                if ($arrowBrace -ge 0) {
                    $insertAt3 = $arrowBrace + 1
                    $snippet3 = "`r`n        `$middleware->web(prepend: [`r`n            \App\Http\Middleware\PreviewProtection::class,`r`n        ]);"
                    $content3 = $content.Substring(0, $insertAt3) + $snippet3 + $content.Substring($insertAt3)
                    [System.IO.File]::WriteAllText($bootstrapApp, $content3, [System.Text.UTF8Encoding]::new($false))
                    Write-Ok "Đã inject middleware (prepend) vào bootstrap/app.php (arrow function pattern)."
                    return $true
                }
            }
        }
    }

    Write-Warn "Không tự inject được middleware. Sử dụng fallback cookie mechanism."
    return $false
}


function Inject-EncryptCookiesExclude([string]$StagingPath, [string]$CookieName) {
    # Thêm tên cookie vào danh sách $except của EncryptCookies middleware.
    # Đây là bước BẮT BUỘC: nếu không làm, Laravel sẽ tự động encrypt
    # cookie pv_guard_* thành chuỗi eyJpdi... trước khi gửi về browser,
    # trong khi .htaccess so sánh với raw hex secret -> không bao giờ
    # khớp -> luôn 403 cho mọi asset CSS/JS/ảnh.
    #
    # Laravel 10 trở xuống: app/Http/Middleware/EncryptCookies.php
    # Laravel 11+: không có file này riêng, dùng withoutEncrypting() trong
    # bootstrap/app.php hoặc tạo custom middleware extend EncryptCookies.
    $encryptPath = Join-Path $StagingPath 'app\Http\Middleware\EncryptCookies.php'
    $bootstrapApp = Join-Path $StagingPath 'bootstrap\app.php'

    # --- Trường hợp 1: Laravel 10 trở xuống (có EncryptCookies.php) ---
    if (Test-Path $encryptPath) {
        $content = Get-Content $encryptPath -Raw
        if ($content -match [Regex]::Escape($CookieName)) {
            Write-Ok "EncryptCookies.php đã có cookie name '$CookieName', bỏ qua."
            return
        }
        # Tìm mảng $except và thêm tên cookie vào
        if ($content -match 'protected\s+\$except\s*=\s*\[([^\]]*)\]') {
            $newExcept = "protected `$except = [`n        '$CookieName',`$1    ]"
            $content = [Regex]::Replace($content,
                'protected\s+\$except\s*=\s*\[([^\]]*)\]',
                "protected `$except = [`n        '$CookieName',`$1    ]")
            [System.IO.File]::WriteAllText($encryptPath, $content, [System.Text.UTF8Encoding]::new($false))
            Write-Ok "Đã thêm '$CookieName' vào EncryptCookies::`$except (Laravel 10-)."
            return
        }
    }

    # --- Trường hợp 2: Laravel 11+ (bootstrap/app.php) ---
    if (Test-Path $bootstrapApp) {
        $content = Get-Content $bootstrapApp -Raw
        if ($content -match [Regex]::Escape($CookieName)) {
            Write-Ok "bootstrap/app.php đã có withoutEncrypting '$CookieName', bỏ qua."
            return
        }
        # Tìm withMiddleware block và thêm withoutEncrypting
        $pattern = '(->withMiddleware\s*\(\s*function\s*\([^\)]*\$middleware[^\)]*\)\s*(?::\s*void\s*)?\{)'
        $m = [Regex]::Match($content, $pattern)
        if ($m.Success) {
            $replacement = $m.Groups[1].Value + "`r`n        `$middleware->encryptCookies(except: ['$CookieName']);"
            $content = $content.Substring(0, $m.Index) + $replacement + $content.Substring($m.Index + $m.Length)
            [System.IO.File]::WriteAllText($bootstrapApp, $content, [System.Text.UTF8Encoding]::new($false))
            Write-Ok "Đã thêm withoutEncrypting '$CookieName' vào bootstrap/app.php (Laravel 11+)."
            return
        }
    }

    # --- Trường hợp 3: Không tìm được cách inject tự động ---
    # Tạo file EncryptCookies.php mới với $except đầy đủ để project dùng
    $mwDir = Join-Path $StagingPath 'app\Http\Middleware'
    New-Item -ItemType Directory -Path $mwDir -Force | Out-Null
    $encryptContent = @"
<?php

namespace App\Http\Middleware;

use Illuminate\Cookie\Middleware\EncryptCookies as Middleware;

class EncryptCookies extends Middleware
{
    /**
     * Cookie không bị encrypt - dùng cho preview asset guard.
     * .htaccess so sánh trực tiếp với raw value, không qua encrypt.
     */
    protected `$except = [
        '$CookieName',
    ];
}
"@
    [System.IO.File]::WriteAllText($encryptPath, $encryptContent, [System.Text.UTF8Encoding]::new($false))
    Write-Ok "Đã tạo EncryptCookies.php mới với '$CookieName' trong `$except."
}

function Get-SmartProductName([string]$FolderLeaf, [string]$BusinessType) {
    $cleanName = ($FolderLeaf -replace '[-_]+', ' ').Trim()

    $typeVietnamese = @{
        technology   = 'Công nghệ & Phần mềm'
        fnb          = 'Ẩm thực & Nhà hàng'
        real_estate  = 'Bất động sản'
        education    = 'Giáo dục & Đào tạo'
        furniture    = 'Nội thất & Không gian sống'
        sanitary     = 'Thiết bị vệ sinh & Phòng tắm'
        fashion      = 'Thời trang & May mặc'
        cosmetic     = 'Mỹ phẩm & Làm đẹp'
        construction = 'Xây dựng & Kiến trúc'
        default      = 'Doanh nghiệp & Dịch vụ'
    }

    $domainName = $typeVietnamese[$BusinessType]
    if (-not $domainName) { $domainName = $typeVietnamese['default'] }

    $ti = (Get-Culture).TextInfo
    $prettyName = $ti.ToTitleCase($cleanName.ToLower())

    if ($cleanName -match '(?i)bds|real|land|nha\s*dat|homedy|bat\s*dong\s*san') {
        $prettyName = ($prettyName -replace '(?i)\b(bds|realestate|land|homedy)\b', '').Trim()
        return "Website Giới thiệu & Môi giới Bất động sản - $prettyName"
    }
    if ($cleanName -match '(?i)fnb|coffee|cafe|restaurant|food|tra\s*sua|nhahang') {
        $prettyName = ($prettyName -replace '(?i)\b(fnb|coffee|cafe|restaurant)\b', '').Trim()
        return "Website Giới thiệu Nhà hàng / Quán Cà phê - $prettyName"
    }
    if ($cleanName -match '(?i)spa|beauty|cosmetic|my\s*pham') {
        $prettyName = ($prettyName -replace '(?i)\b(spa|beauty|cosmetic)\b', '').Trim()
        return "Website Spa, Mỹ phẩm & Chăm sóc sắc đẹp - $prettyName"
    }
    if ($cleanName -match '(?i)shop|store|sales|cart|ban\s*hang|shopee') {
        $prettyName = ($prettyName -replace '(?i)\b(shop|store|sales|cart)\b', '').Trim()
        return "Website Bán hàng & Thương mại điện tử - $prettyName"
    }
    if ($cleanName -match '(?i)edu|course|school|hoc|dao\s*tao') {
        $prettyName = ($prettyName -replace '(?i)\b(edu|course|school)\b', '').Trim()
        return "Website Giáo dục, Trường học & Khóa học trực tuyến - $prettyName"
    }
    if ($cleanName -match '(?i)construct|decor|furniture|noi\s*that|xay\s*dung') {
        $prettyName = ($prettyName -replace '(?i)\b(construct|decor|furniture)\b', '').Trim()
        return "Website Thiết kế Nội thất & Thi công Xây dựng - $prettyName"
    }

    return "Website giới thiệu $domainName - $prettyName"
}

function Get-DefaultAdminCredentials([string]$SrcPath) {
    $seedersDir = Join-Path $SrcPath 'database\seeders'
    if (-not (Test-Path $seedersDir)) { return $null }

    $seederFiles = Get-ChildItem -Path $seedersDir -Filter "*.php" -File
    $credentials = @()

    foreach ($file in $seederFiles) {
        $content = Get-Content $file.FullName -Raw -ErrorAction SilentlyContinue
        if (-not $content) { continue }

        $emailMatches = [Regex]::Matches($content, '(?i)([\x27" \t]*email[\x27" \t]*=>[\x27" \t]*)([a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,})([\x27" \t]*)')
        $passMatches = [Regex]::Matches($content, '(?i)([\x27" \t]*password[\x27" \t]*=>[\x27" \t]*(?:Hash::make\(|bcrypt\(|)([\x27"]?))([^\x27"\)]+)([\x27"\)]*)')

        if ($emailMatches.Count -gt 0) {
            $email = $emailMatches[0].Groups[2].Value
            $password = 'Chưa xác định (Xem trong Seeder)'

            if ($passMatches.Count -gt 0) {
                $password = $passMatches[0].Groups[3].Value
            }

            $credentials += [pscustomobject]@{
                SourceFile = $file.Name
                Email      = $email
                Password   = $password
            }
        }
    }

    if ($credentials.Count -eq 0) {
        $envPath = Join-Path $SrcPath '.env'
        if (Test-Path $envPath) {
            $envContent = Get-Content $envPath -Raw
            $adminEmail = Read-EnvValue $envContent 'ADMIN_EMAIL'
            $adminPass = Read-EnvValue $envContent 'ADMIN_PASSWORD'
            if ($adminEmail) {
                $credentials += [pscustomobject]@{
                    SourceFile = '.env'
                    Email      = $adminEmail
                    Password   = if ($adminPass) { $adminPass } else { 'Chưa xác định' }
                }
            }
        }
    }

    return $credentials
}

function Clean-LaravelRuntime([string]$StagingPath) {
    $pathsToClean = @(
        'bootstrap\cache\*.php',
        'storage\logs\*.log',
        'storage\framework\views\*.php',
        'storage\framework\cache\data\*',
        'storage\framework\sessions\*'
    )
    foreach ($p in $pathsToClean) {
        Remove-Item (Join-Path $StagingPath $p) -Recurse -Force -ErrorAction SilentlyContinue
    }

    $optScriptContent = @'
const fs = require('fs');
const path = require('path');

function deleteFolderRecursive(directoryPath) {
    if (fs.existsSync(directoryPath)) {
        fs.readdirSync(directoryPath).forEach((file) => {
            const curPath = path.join(directoryPath, file);
            if (fs.lstatSync(curPath).isDirectory()) {
                deleteFolderRecursive(curPath);
            } else {
                fs.unlinkSync(curPath);
            }
        });
        fs.rmdirSync(directoryPath);
    }
}

function optimize(dir) {
    let list;
    try { list = fs.readdirSync(dir); } catch(e) { return; }

    list.forEach(file => {
        const fp = path.join(dir, file);
        let stat;
        try { stat = fs.statSync(fp); } catch(e) { return; }

        if (stat.isDirectory()) {
            const base = path.basename(fp).toLowerCase();
            if (fp.includes('vendor') && ['tests', 'test', 'docs', 'doc', 'changelogs', 'changelog', '.git', '.github', 'demo', 'samples'].includes(base)) {
                try { deleteFolderRecursive(fp); } catch(e) {}
            } else {
                optimize(fp);
            }
        } else {
            const ext = path.extname(fp).toLowerCase();
            const base = path.basename(fp).toLowerCase();

            if (['.zip', '.rar', '.7z', '.gz', '.tar', '.map', '.bak'].includes(ext)) {
                if (!fp.includes('storage/app')) {
                    try { fs.unlinkSync(fp); } catch(e) {}
                }
            }
            else if (fp.includes('vendor') && (['.gitignore', '.gitattributes', '.travis.yml', 'readme.md', 'composer.json', 'composer.lock', 'phpunit.xml', 'license'].includes(base) || base.endsWith('.md'))) {
                try { fs.unlinkSync(fp); } catch(e) {}
            }
        }
    });
}

const staging = process.argv[2];
if (staging && fs.existsSync(staging)) {
    optimize(staging);
}
'@

    $optScriptPath = Join-Path $StagingPath "optimize-staging.cjs"
    [System.IO.File]::WriteAllText($optScriptPath, $optScriptContent, [System.Text.UTF8Encoding]::new($false))

    try {
        & cmd /c "node `"$optScriptPath`" `"$StagingPath`""
    }
    catch {
        Write-Warn "Không chạy được Node.js để tối ưu hóa dung lượng staging."
    }
    finally {
        Remove-Item $optScriptPath -Force -ErrorAction SilentlyContinue
    }

    $storageDirs = @(
        'storage\app',
        'storage\app\public',
        'storage\framework',
        'storage\framework\cache',
        'storage\framework\cache\data',
        'storage\framework\sessions',
        'storage\framework\views',
        'storage\logs',
        'bootstrap\cache'
    )
    foreach ($dir in $storageDirs) {
        $full = Join-Path $StagingPath $dir
        if (-not (Test-Path $full)) { New-Item -ItemType Directory -Path $full -Force | Out-Null }
        Set-Content -Path (Join-Path $full '.gitkeep') -Value '' -ErrorAction SilentlyContinue
    }
    Write-Ok "Đã dọn cache/log và tối ưu hóa dung lượng staging."
}

function Copy-ToStaging([string]$SrcPath, [string]$StagingPath, [bool]$IncludeVendor) {
    if (Test-Path $StagingPath) { Remove-Item $StagingPath -Recurse -Force -ErrorAction SilentlyContinue }
    New-Item -ItemType Directory -Path $StagingPath -Force | Out-Null

    $excludeDirs = @('.git', '.github', '.idea', '.vscode', 'node_modules', '__staging_build', '.history', '.expo', '.next')
    if (-not $IncludeVendor) { $excludeDirs += 'vendor' }

    $excludeFiles = @('.env', '.env.*.local', '*.log', '*.db', '*.sqlite', '*.map', 'vite.config.preview.*', 'build-tool*', 'zip-builder*', '*.zip', '*.rar', '*.7z', '*.tar', '*.gz', '*.bak', '*.tmp')

    $args = @($SrcPath, $StagingPath, '/E', '/XD')
    $args += $excludeDirs
    $args += @('/XF')
    $args += $excludeFiles
    $args += @('/NFL', '/NDL', '/NJH', '/NJS', '/nc', '/ns', '/np')

    & robocopy @args | Out-Null
    $code = $LASTEXITCODE
    if ($code -ge 8) { throw "Robocopy thất bại khi copy staging. ExitCode=$code" }
    Write-Ok "Đã copy source sang staging."
}

function Protect-PreviewAssets([string]$StagingPath, [string]$ToolDir) {
    # ============================================================
    # LỚP A: DevTools Detection - đã nhúng trực tiếp vào
    # Write-PreviewMiddlewareFile (trong PHP nowdoc <<<'JS'...JS)
    # Không cần inject riêng ở đây - tránh conflict quote PHP/PS.
    # ============================================================

    # ============================================================
    # LỚP B: JS Obfuscation + CSS Minify
    # ĐÃ SỬA 4 LỖI:
    #  (1) Biến $obfuscator trước đây chỉ tồn tại trong scope của hàm
    #      obfuscateJS() - khi fallback "file tăng >5x" cố gọi lại
    #      obfuscator.obfuscate() ở scope ngoài -> ReferenceError, bị
    #      catch nuốt mất, file đó bị bỏ qua thay vì fallback đúng như
    #      thiết kế. Nay resolve module 1 lần duy nhất ở top-level và
    #      dùng chung một biến cho cả 2 nơi gọi.
    #  (2) searchPaths trước đây không tìm node_modules trong thư mục
    #      chứa chính build-tool.ps1 (ToolDir) - nếu javascript-obfuscator
    #      được cài cạnh tool thay vì trong project/global thì luôn rơi
    #      về nhánh "không có obfuscator" một cách âm thầm. Nay truyền
    #      ToolDir vào script Node và thêm vào danh sách tìm kiếm.
    #  (3) Vite preview config KHÔNG còn xoá console.* (esbuild.drop chỉ
    #      còn xoá 'debugger'), tránh vỡ logic phụ thuộc console.error()
    #      của một số project khác (xem đoạn build Vite bên dưới).
    #  (4) Chỉ đi vào (walk) bên trong thư mục public/ của staging thay
    #      vì toàn bộ staging - tránh đụng vào file .js/.css nằm ngoài
    #      public/ (ví dụ script build phụ trợ, package trong resources/
    #      chưa build...) và giảm rủi ro obfuscate nhầm file không phải
    #      asset thật sự được trình duyệt tải.
    # ============================================================
    $jsScriptContent = @'
const fs = require('fs');
const path = require('path');

function walk(dir) {
    let results = [];
    let list;
    try { list = fs.readdirSync(dir); } catch(e) { return results; }
    list.forEach(file => {
        file = path.join(dir, file);
        let stat;
        try { stat = fs.statSync(file); } catch(e) { return; }
        if (stat && stat.isDirectory()) {
            const base = path.basename(file).toLowerCase();
            if (!['vendor', 'node_modules', 'storage', 'bootstrap', 'database',
                  'routes', 'app', 'config', '.git', 'tests', 'dist'].includes(base)) {
                results = results.concat(walk(file));
            }
        } else {
            results.push(file);
        }
    });
    return results;
}

function minifyCSS(css) {
    return css
        .replace(/\/\*[\s\S]*?\*\//g, '')
        .replace(/\s*([\{\}:;,])\s*/g, '$1')
        .replace(/\s+/g, ' ')
        .trim();
}

// --- (1)+(2) Resolve javascript-obfuscator MỘT LẦN DUY NHẤT ở top-level.
// Dùng chung biến này cho cả obfuscateJS() lẫn nhánh fallback "file tăng
// >5x" bên dưới, tránh lỗi "obfuscator is not defined" khi fallback cố
// gọi lại một biến chỉ tồn tại trong scope hàm khác.
let obfuscatorModule = null;
function resolveObfuscator(stagingPath, toolDir) {
    if (obfuscatorModule) return obfuscatorModule;
    const searchPaths = [
        path.join(stagingPath, 'node_modules', 'javascript-obfuscator'),
        path.join(process.cwd(), 'node_modules', 'javascript-obfuscator'),
        path.join(__dirname, 'node_modules', 'javascript-obfuscator'),
    ];
    if (toolDir) {
        searchPaths.push(path.join(toolDir, 'node_modules', 'javascript-obfuscator'));
    }
    for (const p of searchPaths) {
        if (fs.existsSync(p)) {
            try { obfuscatorModule = require(p); break; } catch (e) {}
        }
    }
    if (!obfuscatorModule) {
        // Thử require thẳng theo tên gói, phòng trường hợp global install
        // hoặc NODE_PATH đã trỏ sẵn tới nơi có javascript-obfuscator.
        try { obfuscatorModule = require('javascript-obfuscator'); } catch (e) {}
    }
    return obfuscatorModule;
}

function obfuscateJS(code, obfuscator) {
    if (!obfuscator) {
        // Không có javascript-obfuscator sẵn -> fallback: chỉ loại
        // comment và minify nhẹ, KHÔNG làm vỡ code (an toàn hơn crash).
        return code.replace(/\/\*[\s\S]*?\*\//g, '').replace(/\n{3,}/g, '\n\n');
    }

    try {
        const result = obfuscator.obfuscate(code, {
                    compact: true,
                    controlFlowFlattening: false,
                    deadCodeInjection: false,
                    debugProtection: false,
                    identifierNamesGenerator: 'hexadecimal',
                    renameGlobals: false,
                    selfDefending: false,
                    stringArray: true,
                    stringArrayEncoding: ['base64'],
                    stringArrayRotate: true,
                    stringArrayShuffle: true,
                    stringArrayCallsTransform: true,
                    stringArrayWrappersCount: 2,
                    stringArrayWrappersType: 'function',
                    unicodeEscapeSequence: false,
                    target: 'browser',
                });
        return result.getObfuscatedCode();
    } catch(e) {
        // Nếu obfuscate lỗi (ví dụ cú pháp ES module lạ không support) ->
        // fallback về minify thuần, không làm vỡ file.
        console.error('Obfuscate warn (fallback to minify):', path.basename(String(e.message || '')));
        return code.replace(/\/\*[\s\S]*?\*\//g, '').replace(/\n{3,}/g, '\n\n');
    }
}

const stagingPath = process.argv[2];
const toolDir = process.argv[3] || '';
if (!stagingPath || !fs.existsSync(stagingPath)) {
    process.exit(1);
}

// (4) CHỈ đi vào thư mục public/ của staging - không đụng tới file .js/.css
// nằm ngoài phạm vi asset thật sự được trình duyệt tải.
const publicRoot = path.join(stagingPath, 'public');
const walkRoot = fs.existsSync(publicRoot) ? publicRoot : stagingPath;

const obfuscator = resolveObfuscator(stagingPath, toolDir);
const files = walk(walkRoot);
let cssCount = 0, jsObf = 0, jsFallback = 0, mapCount = 0, skipped = 0;
let bytesBefore = 0, bytesAfter = 0;

files.forEach(file => {
    const ext = path.extname(file).toLowerCase();
    let stat;
    try { stat = fs.statSync(file); } catch(e) { return; }

    if (ext === '.map') {
        bytesBefore += stat.size;
        try { fs.unlinkSync(file); mapCount++; } catch(e) {}
        return;
    }

    if (['.css', '.scss', '.sass', '.js'].includes(ext)) {
        try {
            const code = fs.readFileSync(file, 'utf8');
            if (!code || !code.trim()) { skipped++; return; }

            bytesBefore += Buffer.byteLength(code, 'utf8');
            let newCode = '';

            if (['.css', '.scss', '.sass'].includes(ext)) {
                newCode = minifyCSS(code);
                cssCount++;
            } else if (ext === '.js') {
                const before = Buffer.byteLength(code);
                newCode = obfuscateJS(code, obfuscator);
                const after = Buffer.byteLength(newCode);
                // Nếu obfuscate làm tăng size quá 5x -> dùng config nhẹ hơn
                // (thường xảy ra với file rất nhỏ <500 bytes do overhead cố định)
                if (obfuscator && after > before * 5) {
                    try {
                        const r2 = obfuscator.obfuscate(code, {
                            compact: true,
                            controlFlowFlattening: false,
                            deadCodeInjection: false,
                            identifierNamesGenerator: 'hexadecimal',
                            renameGlobals: false,
                            selfDefending: false,
                            stringArray: false,
                            unicodeEscapeSequence: true,
                            target: 'browser',
                        });
                        newCode = r2.getObfuscatedCode();
                        jsFallback++;
                    } catch (e2) {
                        // Config nhẹ hơn cũng lỗi -> giữ bản obfuscate ban đầu
                        // (đã có ở newCode), không crash toàn bộ pipeline.
                        jsObf++;
                    }
                } else {
                    jsObf++;
                }
            }

            fs.writeFileSync(file, newCode, 'utf8');
            bytesAfter += Buffer.byteLength(newCode, 'utf8');
        } catch(e) {
            skipped++;
            bytesAfter += stat.size;
        }
    } else {
        bytesAfter += stat.size;
    }
});

const statsFile = path.join(stagingPath, 'minify_stats.json');
fs.writeFileSync(statsFile, JSON.stringify({
    css_minified: cssCount,
    js_obfuscated: jsObf,
    js_fallback: jsFallback,
    maps_removed: mapCount,
    skipped: skipped,
    bytes_before: bytesBefore,
    bytes_after: bytesAfter,
    obfuscator_found: !!obfuscator
}), 'utf8');
'@

    $jsScriptPath = Join-Path $StagingPath "obfuscate-assets.cjs"
    [System.IO.File]::WriteAllText($jsScriptPath, $jsScriptContent, [System.Text.UTF8Encoding]::new($false))

    $stats = [ordered]@{
        css_minified     = 0
        js_obfuscated    = 0
        js_fallback      = 0
        maps_removed     = 0
        skipped          = 0
        bytes_before     = 0
        bytes_after      = 0
        obfuscator_found = $false
    }

    try {
        & cmd /c "node `"$jsScriptPath`" `"$StagingPath`" `"$ToolDir`"" | Out-Null
        $statsFilePath = Join-Path $StagingPath "minify_stats.json"
        if (Test-Path $statsFilePath) {
            $parsed = ConvertFrom-Json (Get-Content $statsFilePath -Raw)
            if (-not $parsed.error) {
                $stats.css_minified = $parsed.css_minified
                $stats.js_obfuscated = $parsed.js_obfuscated
                $stats.js_fallback = $parsed.js_fallback
                $stats.maps_removed = $parsed.maps_removed
                $stats.skipped = $parsed.skipped
                $stats.bytes_before = $parsed.bytes_before
                $stats.bytes_after = $parsed.bytes_after
                $stats.obfuscator_found = $parsed.obfuscator_found
            }
            Remove-Item $statsFilePath -Force -ErrorAction SilentlyContinue
        }
    }
    catch {
        Write-Warn "Không chạy được Node.js asset processor."
    }
    finally {
        Remove-Item $jsScriptPath -Force -ErrorAction SilentlyContinue
    }

    if (-not $stats.obfuscator_found) {
        Write-Warn "Không tìm thấy gói 'javascript-obfuscator' (đã tìm trong staging/toolDir/cwd/global) - JS chỉ được loại bỏ comment, KHÔNG bị obfuscate. Cài bằng: npm i -g javascript-obfuscator (hoặc cài cạnh build-tool.ps1) nếu muốn bật obfuscate thật."
    }

    $savedKB = [Math]::Round((($stats.bytes_before - $stats.bytes_after) / 1KB), 2)
    Write-Ok ("Asset bảo vệ xong (chỉ trong public/): CSS minified={0} | JS obfuscated={1} | JS fallback={2} | map removed={3} | saved≈{4}KB" -f `
            $stats.css_minified, $stats.js_obfuscated, $stats.js_fallback, $stats.maps_removed, $savedKB)
    return [pscustomobject]$stats
}

function New-BuildInfoText(
    [string]$ProjectName,
    [string]$SmartProductName,
    [string]$SrcPath,
    [string]$Target,
    [string]$PackageManager,
    [string]$AppUrl,
    [string]$ZipName,
    [string]$ZipPath,
    [bool]$IsShared,
    [bool]$SkipFrontendBuild,
    [bool]$PreviewProtectionEnabled,
    [bool]$MiddlewareInjected,
    [bool]$AssetMinifyEnabled,
    [object]$AssetStats,
    [string[]]$AllowedIframeDomains,
    [object[]]$AdminCredentials
) {
    $frontendBuildText = if ($SkipFrontendBuild) { 'Skipped' } else { 'Executed when package.json exists' }
    $vendorText = if ($IsShared) { 'Included for shared hosting' } else { 'Not included, install on VPS' }
    $previewText = if ($PreviewProtectionEnabled) { 'Enabled (Cookie-guard asset + CSP iframe whitelist)' } else { 'Disabled' }
    $minifyText = if ($AssetMinifyEnabled) { 'Enabled' } else { 'Disabled' }
    $middlewareText = if ($MiddlewareInjected) { 'Đã inject thành công vào Kernel.php/bootstrap/app.php' } else { 'Thất bại - sử dụng fallback (auto_prepend_file)' }

    $cssCount = 0; $jsObfCount = 0; $jsFallbackCount = 0; $mapCount = 0; $skipCount = 0; $obfFound = $false
    if ($null -ne $AssetStats) {
        $cssCount = $AssetStats.css_minified
        # SỬA LỖI: bản cũ đọc "$AssetStats.js_minified" - property này
        # không hề tồn tại trong object thống kê (chỉ có js_obfuscated /
        # js_fallback), nên BUILD_INFO.txt luôn báo sai "0" bất kể JS có
        # thực sự được xử lý hay không.
        $jsObfCount = $AssetStats.js_obfuscated
        $jsFallbackCount = $AssetStats.js_fallback
        $mapCount = $AssetStats.maps_removed
        $skipCount = $AssetStats.skipped
        if ($AssetStats.PSObject.Properties.Name -contains 'obfuscator_found') {
            $obfFound = $AssetStats.obfuscator_found
        }
    }
    $obfuscatorStatusText = if ($obfFound) { 'javascript-obfuscator: CÓ (JS được obfuscate thật)' } else { 'javascript-obfuscator: KHÔNG tìm thấy (JS chỉ loại bỏ comment, chưa obfuscate)' }

    $iframeDomainsText = "Không có domain nào được whitelist (mọi iframe nhúng từ bên ngoài sẽ bị chặn, kể cả domain trưng bày)."
    if ($AllowedIframeDomains -and $AllowedIframeDomains.Count -gt 0) {
        $iframeDomainsText = ($AllowedIframeDomains | ForEach-Object { "  - $_" }) -join "`r`n"
    }

    $adminCredText = "Không tìm thấy tài khoản admin mẫu trong seeders."
    if ($AdminCredentials -and $AdminCredentials.Count -gt 0) {
        $lines = @()
        foreach ($c in $AdminCredentials) {
            $lines += "  - File: $($c.SourceFile) | Email: $($c.Email) | Mật khẩu: $($c.Password)"
        }
        $adminCredText = $lines -join "`r`n"
    }

    return @"
THÔNG TIN SẢN PHẨM & CẤU HÌNH BUILD
==================================
Tên sản phẩm: $SmartProductName
Mã dự án:     $ProjectName
Thời gian tạo: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
Đường dẫn nguồn: $SrcPath
Kiểu Deploy:   $Target
Trình quản lý gói: $PackageManager
Đường dẫn demo: $AppUrl
File nén ZIP:  $ZipName
Nơi lưu ZIP:   $ZipPath

Tài khoản Admin mặc định phát hiện được:
--------------------------------------
$adminCredText

Cấu hình bảo vệ Preview (Cookie-guard + CSP)
---------------------------------------------
Trạng thái:    $previewText
Middleware:     $middlewareText
Cơ chế:        File .htaccess trong các thư mục asset được TỰ ĐỘNG PHÁT HIỆN
               bên trong public/ (Vite build.outDir hoặc quét trực tiếp).
               CHẶN MỌI request thiếu cookie phiên xem hợp lệ (HTTP 403),
               NGOẠI TRỪ file ảnh/media (đã thêm cờ không phân biệt hoa/
               thường nên ảnh đuôi .PNG/.JPG vẫn hiển thị bình thường).
               Cookie được set tự động bởi PreviewProtection middleware
               hoặc fallback auto_prepend_file ngay khi trang HTML chính
               load thành công - không cần JavaScript, không phụ thuộc
               trình duyệt có chặn script hay không.
Domain được phép nhúng iframe (CSP frame-ancestors):
$iframeDomainsText

Lưu ý quan trọng: nếu domain trưng bày sản phẩm KHÔNG nằm trong danh
sách trên, trình duyệt sẽ tự chặn không cho nhúng iframe (kể cả HTML
chính, không riêng gì CSS/JS/ảnh). Muốn thêm domain mới, chạy lại build
với tham số -AllowedIframeDomains "domain1,domain2".

Cấu hình chi tiết khác
----------------------
Thư mục vendor: $vendorText
Build frontend: $frontendBuildText
Minify/Obfuscate CSS/JS (chỉ trong public/): $minifyText
$obfuscatorStatusText

Thống kê minify Assets
-----------------------
CSS/SCSS/SASS đã nén: $cssCount
JS đã obfuscate (config đầy đủ): $jsObfCount
JS đã obfuscate (config fallback nhẹ, dùng khi file nhỏ tăng size >5x): $jsFallbackCount
File Source Map đã xóa: $mapCount
Bỏ qua (không thay đổi): $skipCount

Các tệp cấu hình quan trọng trong ZIP
-------------------------------------
- .env (Cấu hình môi trường sản xuất, gồm khoá cookie bảo vệ asset)
- .htaccess (Chống loop, tăng giới hạn tài nguyên PHP)
- .htaccess trong từng thư mục asset được phát hiện trong public/ (chặn
  truy cập trực tiếp CSS/JS, cho phép ảnh)
- DEPLOY_README.txt (Hướng dẫn deploy nhanh)
- BUILD_INFO.txt (Tệp thông tin này)
- public/.htaccess (Cấu hình rewrite của Laravel)

Hướng dẫn deploy
----------------
1. Tải tệp ZIP lên thư mục gốc của tên miền/subdomain trên cPanel (InterData).
2. Giải nén tệp ZIP trực tiếp tại đó.
3. Chỉnh sửa cấu hình database trong file .env vừa giải nén (nếu cần).
4. Run AutoSSL trên cPanel để nhận chứng chỉ HTTPS - BẮT BUỘC vì cookie
   bảo vệ asset dùng SameSite=None;Secure, chỉ hoạt động trên HTTPS.
5. Truy cập website. Hệ thống sẽ tự động tạo symlink public/storage cho bạn khi chạy lần đầu.

Cách kiểm tra nhanh sau khi deploy (test thủ công)
----------------------------------------------------
1. Mở trang demo bằng trình duyệt bình thường -> phải hiển thị đầy đủ,
   kể cả ảnh có đuôi viết hoa (.PNG/.JPG) nếu project có dùng.
2. F12 -> tab Network -> click vào 1 file .css hoặc .js bất kỳ trong
   thư mục asset đã phát hiện -> copy URL -> mở tab Ẩn danh
   (Incognito/Private) -> dán URL đó -> PHẢI nhận trang trắng/403 Forbidden.
   Nếu vẫn tải được nội dung -> báo lại để kiểm tra (có thể .htaccess
   chưa được hosting đọc, cần kiểm tra mod_rewrite có bật không).
3. Thử nhúng domain demo vào 1 trang HTML test bất kỳ KHÔNG nằm trong
   danh sách whitelist bằng <iframe src="..."></iframe> -> phải bị trình
   duyệt chặn (xem Console sẽ báo lỗi "Refused to display ... in a frame").

Lưu ý bảo mật
-------------
Bản build này có 2 lớp bảo vệ độc lập:
1. Cookie-guard .htaccess (lớp chính, chặn THẬT việc tải asset trực tiếp,
   hoạt động bất kể JavaScript có chạy hay không).
2. CSP frame-ancestors (chặn nhúng iframe từ domain lạ).
Lớp obfuscate HTML bằng base64+JS chỉ là lớp phụ làm khó "View Source"
thông thường, không phải lớp bảo mật chính - không thể chặn 100% việc
xem HTML nếu người dùng cố tình (đây là giới hạn vật lý của trình duyệt,
không phải lỗi của bản build này).
"@
}

function Write-BuildInfoFile([string]$OutputPath, [string]$Content) {
    [System.IO.File]::WriteAllText($OutputPath, $Content, [System.Text.UTF8Encoding]::new($false))
}

function Create-Readme([string]$StagingPath, [string]$Target, [string]$AppUrl) {
    $readme = @"
LARAVEL DEPLOY PACKAGE
======================

Target: $Target
APP_URL: $AppUrl

Shared-root:
- Upload ZIP vào thư mục domain/subdomain, ví dụ /home/user/bds-24h.khoweb.site
- Extract ngay tại đó.
- Document Root có thể giữ ở thư mục gốc domain.
- File .htaccess root sẽ rewrite request vào /public.

Shared-public:
- Upload ZIP vào thư mục cha của public.
- cPanel Document Root phải trỏ vào /public.

Checklist sau khi extract:
1. Kiểm tra có vendor/autoload.php.
2. Kiểm tra có .env.
3. Sửa DB_DATABASE, DB_USERNAME, DB_PASSWORD nếu cần.
4. Chmod storage và bootstrap/cache writable nếu hosting yêu cầu.
5. Run AutoSSL trên cPanel (BẮT BUỘC để cookie bảo vệ asset hoạt động).
6. Kiểm tra mod_rewrite đã bật trên hosting (cần cho .htaccess chặn asset).
7. Đảm bảo hosting cho phép php_value trong .htaccess (cho fallback cookie).

Lỗi 500 thường gặp:
- Thiếu vendor/autoload.php
- Thiếu APP_KEY trong .env
- Sai DB_DATABASE / DB_USERNAME / DB_PASSWORD
- storage hoặc bootstrap/cache không writable
- PHP version hosting thấp hơn version Laravel yêu cầu

Nếu asset (CSS/JS/ảnh) không hiển thị dù đã đăng nhập đúng:
- Kiểm tra site đã chạy HTTPS chưa (Run AutoSSL) - cookie SameSite=None
  bắt buộc cần HTTPS, nếu không trình duyệt sẽ tự huỷ cookie.
- Kiểm tra hosting có hỗ trợ mod_rewrite trong .htaccess không (hầu hết
  shared hosting cPanel/LiteSpeed đều có sẵn).
- Kiểm tra hosting có cho phép php_value trong .htaccess không (cần cho
  fallback cookie mechanism). Nếu không, cần cấu hình auto_prepend_file
  trong php.ini hoặc .user.ini thay thế.
- Nếu build tool báo "Không tự inject được middleware" (xem log lúc
  build): Tool đã tự động sử dụng fallback cookie mechanism
  (auto_prepend_file) để đảm bảo cookie luôn được set. Kiểm tra file
  preview-cookie.php tồn tại trong zip và hosting hỗ trợ php_value.
"@
    [System.IO.File]::WriteAllText((Join-Path $StagingPath 'DEPLOY_README.txt'), $readme, [System.Text.UTF8Encoding]::new($false))
}

function Invoke-Checked([string]$File, [string[]]$Arguments, [string]$WorkingDirectory) {
    Push-Location $WorkingDirectory
    function Convert-ToSlug([string]$Text) {
        if (-not $Text) { return 'product' }
        $normalized = $Text.Normalize([Text.NormalizationForm]::FormD)
        $chars = New-Object System.Text.StringBuilder
        foreach ($ch in $normalized.ToCharArray()) {
            $cat = [Globalization.CharUnicodeInfo]::GetUnicodeCategory($ch)
            if ($cat -ne [Globalization.UnicodeCategory]::NonSpacingMark) { [void]$chars.Append($ch) }
        }
        $slug = $chars.ToString().ToLowerInvariant()
        $slug = $slug -replace 'đ', 'd'
        $slug = $slug -replace '[^a-z0-9]+', '-'
        $slug = $slug.Trim('-')
        if (-not $slug) { $slug = 'product' }
        return $slug
    }

    function Escape-XmlText([object]$Value) {
        if ($null -eq $Value) { return 'NULL' }
        $s = [string]$Value
        if ($s.Length -eq 0) { return '' }
        return [System.Security.SecurityElement]::Escape($s)
    }

    function Add-DocxParagraph([System.Text.StringBuilder]$Sb, [string]$Text, [string]$Style = '') {
        $styleXml = ''
        if ($Style) { $styleXml = '<w:pPr><w:pStyle w:val="' + $Style + '"/></w:pPr>' }
        [void]$Sb.Append('<w:p>' + $styleXml + '<w:r><w:t xml:space="preserve">' + (Escape-XmlText $Text) + '</w:t></w:r></w:p>')
    }

    function Add-DocxTable([System.Text.StringBuilder]$Sb, [object[]]$Rows) {
        [void]$Sb.Append('<w:tbl><w:tblPr><w:tblStyle w:val="TableGrid"/><w:tblW w:w="0" w:type="auto"/><w:tblLook w:val="04A0"/></w:tblPr>')
        foreach ($row in $Rows) {
            [void]$Sb.Append('<w:tr>')
            foreach ($cell in $row) {
                [void]$Sb.Append('<w:tc><w:tcPr><w:tcW w:w="0" w:type="auto"/></w:tcPr><w:p><w:r><w:t xml:space="preserve">' + (Escape-XmlText $cell) + '</w:t></w:r></w:p></w:tc>')
            }
            [void]$Sb.Append('</w:tr>')
        }
        [void]$Sb.Append('</w:tbl>')
    }

    function New-DefaultProductSchema {
        $schema = [ordered]@{}
        $schema['product_catalogues'] = @('id', 'parent_id', 'lft', 'rgt', 'level', 'image', 'icon', 'album', 'publish', 'follow', 'order', 'user_id', 'deleted_at', 'created_at', 'updated_at', 'attribute', 'sort', 'short_name')
        $schema['product_catalogue_language'] = @('product_catalogue_id', 'language_id', 'name', 'description', 'content', 'meta_title', 'meta_keyword', 'meta_description', 'canonical', 'created_at', 'updated_at')
        $schema['products'] = @('id', 'product_catalogue_id', 'image', 'image_tablet', 'image_phone', 'icon', 'album', 'publish', 'follow', 'order', 'user_id', 'deleted_at', 'created_at', 'updated_at', 'code', 'price', 'level', 'is_featured', 'promotion_price', 'attributeCatalogue', 'attribute', 'variant', 'qrcode', 'seller_id', 'origin_sale', 'sale', 'view_count', 'buy_count', 'color', 'demo_url', 'version')
        $schema['product_language'] = @('product_id', 'language_id', 'name', 'description', 'content', 'meta_title', 'meta_keyword', 'meta_description', 'canonical', 'created_at', 'updated_at')
        $schema['product_catalogue_product'] = @('product_catalogue_id', 'product_id')
        $schema['product_variants'] = @('id', 'product_id', 'code', 'quantity', 'sku', 'price', 'barcode', 'file_name', 'file_url', 'album', 'publish', 'user_id', 'deleted_at', 'created_at', 'updated_at', 'uuid')
        $schema['product_variant_language'] = @('id', 'product_variant_id', 'language_id', 'name', 'created_at', 'updated_at')
        $schema['product_variant_attribute'] = @('product_variant_id', 'attribute_id', 'created_at', 'updated_at')
        return $schema
    }

    function Get-ProductSchema([string]$SrcPath, [string]$SchemaSqlPath) {
        $sql = ''
        $candidates = @()
        if ($SchemaSqlPath) { $candidates += $SchemaSqlPath }
        $scriptRoot = $PSScriptRoot
        if ($scriptRoot) { $candidates += (Join-Path $scriptRoot 'enterprise_solution_product_tables.sql') }
        $candidates += (Join-Path $SrcPath 'enterprise_solution_product_tables.sql')

        foreach ($path in $candidates) {
            if ($path -and (Test-Path $path)) {
                $sql = Get-Content $path -Raw -ErrorAction SilentlyContinue
                if ($sql) { break }
            }
        }

        if (-not $sql) {
            $migrationFiles = Get-ChildItem -Path (Join-Path $SrcPath 'database') -Recurse -File -Include '*.php' -ErrorAction SilentlyContinue |
            Where-Object { $_.FullName -match 'product' } | Select-Object -First 80
            foreach ($f in $migrationFiles) { $sql += "`n" + (Get-Content $f.FullName -Raw -ErrorAction SilentlyContinue) }
        }

        if ($sql) {
            $schema = [ordered]@{}
            $matches = [Regex]::Matches($sql, '(?is)CREATE\s+TABLE\s+`?([a-zA-Z0-9_]+)`?\s*\((.*?)\)\s*(ENGINE|;|$)')
            foreach ($m in $matches) {
                $table = $m.Groups[1].Value
                if ($table -notlike 'product*') { continue }
                $body = $m.Groups[2].Value
                $cols = @()
                foreach ($line in ($body -split "`n")) {
                    $line = $line.Trim()
                    $cm = [Regex]::Match($line, '^`([^`]+)`\s+')
                    if ($cm.Success) { $cols += $cm.Groups[1].Value }
                }
                if ($cols.Count -gt 0) { $schema[$table] = $cols }
            }
            if ($schema.Count -gt 0) { return $schema }
        }

        return New-DefaultProductSchema
    }

    function Get-BaseProfile([string]$SrcPath, [string]$ForcedType, [string]$ForcedBrand, [string]$AppUrl) {
        $brand = $ForcedBrand
        $envPath = Join-Path $SrcPath '.env'
        if (-not $brand -and (Test-Path $envPath)) {
            $env = Get-Content $envPath -Raw -ErrorAction SilentlyContinue
            $brand = Read-EnvValue $env 'APP_NAME'
            $brand = $brand.Trim('"').Trim("'")
        }
        if (-not $brand) { $brand = Split-Path $SrcPath -Leaf }
        $brand = ($brand -replace '[-_]+', ' ').Trim()
        if (-not $brand) { $brand = 'Demo Brand' }

        $allowedTypes = @('technology', 'fnb', 'real_estate', 'education', 'furniture', 'sanitary', 'fashion', 'cosmetic', 'construction', 'default')
        $type = $ForcedType
        $haystack = ''
        try {
            $files = Get-ChildItem -Path $SrcPath -Recurse -File -Include '*.php', '*.blade.php', '*.vue', '*.js', '*.ts', '*.json', '*.md', '*.scss', '*.css' -ErrorAction SilentlyContinue |
            Where-Object { $_.FullName -notmatch '\\(vendor|node_modules|storage|bootstrap\\cache|__staging_build|\.git)\\' } |
            Select-Object -First 350
            foreach ($f in $files) {
                if ($haystack.Length -gt 800000) { break }
                $haystack += "`n" + (Get-Content $f.FullName -Raw -ErrorAction SilentlyContinue)
            }
        }
        catch {}

        if (-not $type -or $type -eq 'auto') {
            $scores = [ordered]@{
                technology = 0; fnb = 0; real_estate = 0; education = 0; furniture = 0; sanitary = 0; fashion = 0; cosmetic = 0; construction = 0; default = 0
            }
            $keywords = @{
                technology   = @('website', 'web', 'software', 'app', 'crm', 'erp', 'digital', 'seo', 'landing', 'hosting', 'domain', 'technology', 'công nghệ', 'phần mềm')
                fnb          = @('coffee', 'cafe', 'restaurant', 'menu', 'drink', 'food', 'fnb', 'trà sữa', 'đồ uống', 'nhà hàng', 'ẩm thực')
                real_estate  = @('bất động sản', 'du an', 'dự án', 'căn hộ', 'nhà phố', 'chung cư', 'real estate', 'property')
                education    = @('tuyển sinh', 'đại học', 'khóa học', 'education', 'student', 'course', 'học viên', 'đào tạo')
                furniture    = @('nội thất', 'sofa', 'bàn ghế', 'furniture', 'decor', 'home living')
                sanitary     = @('lavabo', 'vòi sen', 'sen vòi', 'thiết bị vệ sinh', 'bồn cầu', 'phòng tắm', 'bathroom')
                fashion      = @('fashion', 'thời trang', 'áo', 'quần', 'váy', 'giày', 'túi')
                cosmetic     = @('cosmetic', 'mỹ phẩm', 'skincare', 'serum', 'kem dưỡng', 'làm đẹp')
                construction = @('xây dựng', 'vật liệu', 'construction', 'contractor', 'kiến trúc', 'công trình')
            }
            foreach ($k in $keywords.Keys) {
                foreach ($word in $keywords[$k]) {
                    $scores[$k] += ([Regex]::Matches($haystack, [Regex]::Escape($word), [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)).Count
                }
            }
            $best = $scores.GetEnumerator() | Sort-Object -Property Value -Descending | Select-Object -First 1
            if ($best.Value -gt 0) { $type = $best.Key } else { $type = 'technology' }
        }
        if ($allowedTypes -notcontains $type) { $type = 'technology' }

        $color = '#0f766e'
        $hexes = [Regex]::Matches($haystack, '#[0-9a-fA-F]{6}') | ForEach-Object { $_.Value.ToLowerInvariant() } | Where-Object { $_ -notin @('#ffffff', '#000000', '#fefefe', '#eeeeee', '#e5e7eb') } | Select-Object -First 1
        if ($hexes) { $color = $hexes }

        return [ordered]@{ brand = $brand; business_type = $type; app_url = $AppUrl; primary_color = $color }
    }

    function Get-ProductBlueprints([string]$Type, [string]$Brand, [int]$Count) {
        switch ($Type) {
            'fnb' {
                $items = @(
                    @{ name = 'Combo cà phê rang xay Signature'; category = 'Đồ uống chủ lực'; short = 'Combo cà phê rang xay phù hợp bán online và dùng tại cửa hàng.'; price = 189000; sale = 8; unit = 'Combo'; features = @('Hương vị cân bằng', 'Bao bì thương hiệu', 'Phù hợp takeaway') },
                    @{ name = 'Trà sữa kem cheese đặc biệt'; category = 'Đồ uống chủ lực'; short = 'Sản phẩm trà sữa dễ bán, phù hợp nhóm khách trẻ.'; price = 59000; sale = 10; unit = 'Ly'; features = @('Vị béo nhẹ', 'Topping tùy chọn', 'Size M/L') },
                    @{ name = 'Set bánh ngọt dùng kèm cà phê'; category = 'Bánh và món kèm'; short = 'Set bánh ngọt tăng giá trị đơn hàng cho menu F&B.'; price = 129000; sale = 5; unit = 'Set'; features = @('Dễ pairing', 'Đóng gói đẹp', 'Phục vụ nhanh') }
                )
            }
            'sanitary' {
                $items = @(
                    @{ name = 'Bộ sen vòi nóng lạnh hiện đại'; category = 'Sen vòi phòng tắm'; short = 'Bộ sen vòi thiết kế tối giản, phù hợp phòng tắm gia đình.'; price = 2450000; sale = 12; unit = 'Bộ'; features = @('Chất liệu đồng mạ', 'Dễ lắp đặt', 'Bảo hành rõ ràng') },
                    @{ name = 'Lavabo đặt bàn cao cấp'; category = 'Lavabo và chậu rửa'; short = 'Lavabo đặt bàn kiểu dáng gọn, hợp nhiều phong cách nội thất.'; price = 1850000; sale = 10; unit = 'Cái'; features = @('Men sáng', 'Chống bám bẩn', 'Dễ vệ sinh') },
                    @{ name = 'Combo phụ kiện phòng tắm đồng bộ'; category = 'Phụ kiện phòng tắm'; short = 'Combo phụ kiện giúp hoàn thiện không gian phòng tắm.'; price = 950000; sale = 8; unit = 'Combo'; features = @('Đồng bộ màu sắc', 'Lắp đặt nhanh', 'Tối ưu chi phí') }
                )
            }
            'real_estate' {
                $items = @(
                    @{ name = 'Gói đăng tin dự án nổi bật'; category = 'Gói dịch vụ BĐS'; short = 'Gói hiển thị dự án nổi bật giúp tăng lượt tiếp cận khách hàng.'; price = 2500000; sale = 10; unit = 'Gói'; features = @('Hiển thị nổi bật', 'Tối ưu lead', 'Báo cáo lượt xem') },
                    @{ name = 'Gói landing page dự án bất động sản'; category = 'Gói dịch vụ BĐS'; short = 'Landing page giới thiệu dự án, tiện ích, bảng giá và form tư vấn.'; price = 8500000; sale = 12; unit = 'Gói'; features = @('Form tư vấn', 'Gallery dự án', 'CTA rõ ràng') }
                )
            }
            'education' {
                $items = @(
                    @{ name = 'Gói tư vấn tuyển sinh trực tuyến'; category = 'Dịch vụ giáo dục'; short = 'Gói tư vấn và thu lead tuyển sinh cho chương trình đào tạo.'; price = 1500000; sale = 10; unit = 'Gói'; features = @('Kịch bản tư vấn', 'Form đăng ký', 'Theo dõi lead') },
                    @{ name = 'Khóa học nền tảng kỹ năng số'; category = 'Khóa học'; short = 'Khóa học cơ bản giúp học viên làm quen quy trình làm việc số.'; price = 990000; sale = 15; unit = 'Khóa'; features = @('Video bài giảng', 'Tài liệu học', 'Chứng nhận hoàn thành') }
                )
            }
            'furniture' {
                $items = @(
                    @{ name = 'Bộ sofa phòng khách tối giản'; category = 'Nội thất phòng khách'; short = 'Bộ sofa kiểu dáng hiện đại phù hợp căn hộ và nhà phố.'; price = 12500000; sale = 10; unit = 'Bộ'; features = @('Khung chắc chắn', 'Vải dễ vệ sinh', 'Màu trung tính') },
                    @{ name = 'Bàn ăn gỗ 4 ghế'; category = 'Nội thất phòng ăn'; short = 'Bộ bàn ăn gọn, phù hợp không gian gia đình nhỏ.'; price = 6900000; sale = 8; unit = 'Bộ'; features = @('Gỗ xử lý bề mặt', 'Thiết kế gọn', 'Dễ phối nội thất') }
                )
            }
            'fashion' {
                $items = @(
                    @{ name = 'Áo sơ mi basic cao cấp'; category = 'Thời trang nam nữ'; short = 'Áo sơ mi form dễ mặc, phù hợp đi làm và đi chơi.'; price = 420000; sale = 10; unit = 'Cái'; features = @('Chất vải thoáng', 'Form dễ phối', 'Nhiều size') },
                    @{ name = 'Set outfit công sở tối giản'; category = 'Set phối sẵn'; short = 'Set phối sẵn giúp khách chọn nhanh outfit hằng ngày.'; price = 890000; sale = 12; unit = 'Set'; features = @('Phối sẵn', 'Tông màu dễ mặc', 'Tiết kiệm thời gian') }
                )
            }
            'cosmetic' {
                $items = @(
                    @{ name = 'Serum dưỡng da phục hồi'; category = 'Chăm sóc da'; short = 'Serum dưỡng da dùng cho routine chăm sóc da hằng ngày.'; price = 590000; sale = 10; unit = 'Chai'; features = @('Kết cấu nhẹ', 'Dễ thấm', 'Dùng sáng/tối') },
                    @{ name = 'Kem dưỡng ẩm khóa nước'; category = 'Chăm sóc da'; short = 'Kem dưỡng giúp hoàn thiện bước dưỡng ẩm cơ bản.'; price = 450000; sale = 8; unit = 'Hũ'; features = @('Dưỡng ẩm tốt', 'Không quá nặng mặt', 'Phù hợp nhiều loại da') }
                )
            }
            'construction' {
                $items = @(
                    @{ name = 'Gói thiết kế kiến trúc nhà phố'; category = 'Dịch vụ xây dựng'; short = 'Gói thiết kế kiến trúc phù hợp nhà phố và công trình dân dụng.'; price = 15000000; sale = 8; unit = 'Gói'; features = @('Hồ sơ thiết kế', 'Tư vấn vật liệu', 'Bám sát nhu cầu') },
                    @{ name = 'Gói thi công hoàn thiện cơ bản'; category = 'Dịch vụ xây dựng'; short = 'Gói thi công hoàn thiện giúp chủ đầu tư kiểm soát chi phí.'; price = 75000000; sale = 5; unit = 'Gói'; features = @('Dự toán rõ', 'Tiến độ minh bạch', 'Nghiệm thu từng hạng mục') }
                )
            }
            default {
                $items = @(
                    @{ name = 'Gói thiết kế website doanh nghiệp'; category = 'Giải pháp website'; short = 'Gói website giới thiệu công ty, dịch vụ, dự án và form liên hệ.'; price = 6500000; sale = 10; unit = 'Gói'; features = @('UI responsive', 'Quản trị nội dung', 'Tối ưu SEO cơ bản') },
                    @{ name = 'Landing page bán hàng chuyển đổi cao'; category = 'Giải pháp website'; short = 'Landing page tập trung CTA, nội dung bán hàng và tracking chiến dịch.'; price = 3500000; sale = 12; unit = 'Gói'; features = @('CTA rõ ràng', 'Form nhận lead', 'Tốc độ tải tốt') },
                    @{ name = 'Website thương mại điện tử cơ bản'; category = 'Giải pháp e-commerce'; short = 'Website bán hàng có danh mục sản phẩm, giỏ hàng và quản lý đơn.'; price = 12500000; sale = 10; unit = 'Gói'; features = @('Danh mục sản phẩm', 'Giỏ hàng', 'Quản lý đơn hàng') },
                    @{ name = 'Module affiliate cho website bán hàng'; category = 'Module mở rộng'; short = 'Module tiếp thị liên kết hỗ trợ tracking, hoa hồng và đối soát.'; price = 9000000; sale = 8; unit = 'Module'; features = @('Tracking click', 'Tính hoa hồng', 'Báo cáo affiliate') },
                    @{ name = 'Module quản lý nội dung động'; category = 'Module mở rộng'; short = 'Module widget/section động giúp admin tự cấu hình nội dung trang.'; price = 7500000; sale = 10; unit = 'Module'; features = @('Widget động', 'Form field linh hoạt', 'Dễ tái sử dụng') },
                    @{ name = 'Gói tối ưu tốc độ và SEO kỹ thuật'; category = 'Dịch vụ tối ưu'; short = 'Gói rà soát hiệu năng, cấu trúc SEO và các lỗi kỹ thuật quan trọng.'; price = 4200000; sale = 7; unit = 'Gói'; features = @('Audit hiệu năng', 'Tối ưu metadata', 'Sitemap/robots') },
                    @{ name = 'Gói bảo trì website hằng tháng'; category = 'Dịch vụ vận hành'; short = 'Gói bảo trì giúp website ổn định, cập nhật và xử lý lỗi định kỳ.'; price = 1800000; sale = 0; unit = 'Tháng'; features = @('Backup định kỳ', 'Fix lỗi nhỏ', 'Theo dõi uptime') },
                    @{ name = 'Gói triển khai hosting và SSL'; category = 'Dịch vụ vận hành'; short = 'Gói cấu hình hosting, domain, SSL và môi trường deploy.'; price = 2200000; sale = 5; unit = 'Gói'; features = @('Cấu hình domain', 'SSL HTTPS', 'Checklist deploy') }
                )
            }
        }

        while ($items.Count -lt $Count) {
            $n = $items.Count + 1
            $items += @{ name = "Sản phẩm mở rộng $n của $Brand"; category = 'Sản phẩm mở rộng'; short = "Sản phẩm mẫu được sinh theo ngữ cảnh base $Brand."; price = (1500000 + $n * 500000); sale = 5; unit = 'Gói'; features = @('Thông tin đầy đủ', 'Có thể chỉnh trong admin', 'Phù hợp seed dữ liệu') }
        }
        return ($items | Select-Object -First $Count)
    }

    function New-GeneratedDefaultValue([string]$Table, [string]$Column, [string]$Now) {
        switch -Regex ($Column) {
            '^(created_at|updated_at)$' { return $Now }
            '^deleted_at$' { return 'NULL' }
            '^(image|image_tablet|image_phone|icon|album|file_name|file_url|qrcode|demo_url|version|canonical|description|content|meta_title|meta_keyword|meta_description|name|short_name|code|sku|barcode|uuid|color)$' { return '' }
            '^(publish|follow)$' { return 1 }
            '^(order|sort|level|lft|rgt|parent_id|price|promotion_price|origin_sale|sale|view_count|buy_count|quantity|user_id|seller_id|language_id|product_catalogue_id|product_id|product_variant_id|attribute_id|is_featured)$' { return 0 }
            default { return '' }
        }
    }

    function New-RowForSchema([string]$Table, $Values, $Schema, [string]$Now) {
        $row = [ordered]@{}
        foreach ($col in $Schema[$Table]) {
            if ($Values.ContainsKey($col)) { $row[$col] = $Values[$col] }
            else { $row[$col] = New-GeneratedDefaultValue $Table $col $Now }
        }
        return $row
    }

    function New-CkeditorProductContent($Product, $Profile) {
        $features = $Product.features -join '</li><li>'
        $brand = $Profile.brand
        return "<h2>$($Product.name)</h2><p>$($Product.short)</p><h3>Điểm nổi bật</h3><ul><li>$features</li></ul><h3>Phù hợp cho</h3><p>Sản phẩm phù hợp với khách hàng của $brand cần giải pháp rõ ràng, dễ triển khai và dễ quản trị trong admin.</p><h3>Thông tin triển khai</h3><p>Dữ liệu này được sinh tự động khi build base, có thể dùng làm nội dung mẫu để import hoặc nhập thủ công vào module product.</p>"
    }

    function New-ProductGeneratedRecords($Schema, $Profile, [int]$Count) {
        $now = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
        $brand = $Profile.brand
        $appUrl = $Profile.app_url
        if ($appUrl) { $appUrl = $appUrl.TrimEnd('/') }
        $items = Get-ProductBlueprints $Profile.business_type $brand $Count
        $records = @{}
        foreach ($table in $Schema.Keys) { $records[$table] = @() }

        $categoryMap = [ordered]@{}
        foreach ($p in $items) { if (-not $categoryMap.Contains($p.category)) { $categoryMap[$p.category] = $categoryMap.Count + 1 } }

        foreach ($catName in $categoryMap.Keys) {
            $catId = $categoryMap[$catName]
            $catSlug = Convert-ToSlug $catName
            if ($Schema.Contains('product_catalogues')) {
                $records['product_catalogues'] += New-RowForSchema 'product_catalogues' ([ordered]@{
                        id = $catId; parent_id = 0; lft = (($catId - 1) * 2 + 1); rgt = (($catId - 1) * 2 + 2); level = 1;
                        image = "/userfiles/product-catalogues/$catSlug/cover.webp"; icon = "/userfiles/product-catalogues/$catSlug/icon.svg";
                        album = (ConvertTo-Json @("/userfiles/product-catalogues/$catSlug/cover.webp") -Compress);
                        publish = 1; follow = 1; order = $catId; user_id = 1; deleted_at = 'NULL'; created_at = $now; updated_at = $now;
                        attribute = '[]'; sort = $catId; short_name = $catSlug
                    }) $Schema $now
            }
            if ($Schema.Contains('product_catalogue_language')) {
                $records['product_catalogue_language'] += New-RowForSchema 'product_catalogue_language' ([ordered]@{
                        product_catalogue_id = $catId; language_id = 1; name = $catName;
                        description = "Nhóm $catName được sinh theo ngữ cảnh base $brand.";
                        content = "<p>Danh mục $catName tập hợp các sản phẩm/dịch vụ phù hợp với định hướng nội dung của $brand.</p>";
                        meta_title = "$catName | $brand"; meta_keyword = "$catName, $brand";
                        meta_description = "Danh mục $catName của $brand."; canonical = $catSlug; created_at = $now; updated_at = $now
                    }) $Schema $now
            }
        }

        $productId = 1
        $variantId = 1
        $variantLangId = 1
        foreach ($p in $items) {
            $slug = Convert-ToSlug $p.name
            $catId = $categoryMap[$p.category]
            $sale = [int]$p.sale
            $price = [int]$p.price
            $promo = if ($sale -gt 0) { [Math]::Round($price * (100 - $sale) / 100, 0) } else { $price }
            $codePrefix = ((Convert-ToSlug $brand) -replace '-', '').ToUpperInvariant()
            if ($codePrefix.Length -gt 4) { $codePrefix = $codePrefix.Substring(0, 4) }
            if (-not $codePrefix) { $codePrefix = 'PRD' }
            $code = ('{0}-{1:000}' -f $codePrefix, $productId)
            $canonical = "san-pham/$slug"
            $demoUrl = if ($appUrl) { "$appUrl/$canonical" } else { "/$canonical" }
            $album = ConvertTo-Json @("/userfiles/products/$slug/$slug-1.webp", "/userfiles/products/$slug/$slug-2.webp", "/userfiles/products/$slug/$slug-3.webp") -Compress
            $variantJson = ConvertTo-Json @(
                @{name = 'Standard'; price = $promo; sku = "$code-STD" },
                @{name = 'Premium'; price = ([int]($promo * 1.35)); sku = "$code-PRM" }
            ) -Compress
            $attrCatalogue = ConvertTo-Json @('Gói', 'Đơn vị', 'Tính năng') -Compress
            $attr = ConvertTo-Json ([ordered]@{ goi = 'Standard/Premium'; don_vi = $p.unit; tinh_nang = $p.features }) -Compress -Depth 4

            if ($Schema.Contains('products')) {
                $records['products'] += New-RowForSchema 'products' ([ordered]@{
                        id = $productId; product_catalogue_id = $catId;
                        image = "/userfiles/products/$slug/$slug-desktop.webp";
                        image_tablet = "/userfiles/products/$slug/$slug-tablet.webp";
                        image_phone = "/userfiles/products/$slug/$slug-mobile.webp";
                        icon = "/userfiles/products/$slug/icon.svg"; album = $album;
                        publish = 1; follow = 1; order = $productId; user_id = 1; deleted_at = 'NULL'; created_at = $now; updated_at = $now;
                        code = $code; price = $price; level = 0; is_featured = ($(if ($productId -le 3) { 1 } else { 0 }));
                        promotion_price = $promo; attributeCatalogue = $attrCatalogue; attribute = $attr; variant = $variantJson;
                        qrcode = 'NULL'; seller_id = 'NULL'; origin_sale = $price; sale = $sale; view_count = 0; buy_count = 0;
                        color = $Profile.primary_color; demo_url = $demoUrl; version = '1.0.0'
                    }) $Schema $now
            }
            if ($Schema.Contains('product_language')) {
                $records['product_language'] += New-RowForSchema 'product_language' ([ordered]@{
                        product_id = $productId; language_id = 1; name = $p.name; description = $p.short;
                        content = (New-CkeditorProductContent $p $Profile);
                        meta_title = "$($p.name) | $brand"; meta_keyword = "$($p.name), $($p.category), $brand";
                        meta_description = $p.short; canonical = $canonical; created_at = $now; updated_at = $now
                    }) $Schema $now
            }
            if ($Schema.Contains('product_catalogue_product')) {
                $records['product_catalogue_product'] += New-RowForSchema 'product_catalogue_product' ([ordered]@{ product_catalogue_id = $catId; product_id = $productId }) $Schema $now
            }

            $variantNames = @('Standard', 'Premium')
            for ($i = 0; $i -lt $variantNames.Count; $i++) {
                $vn = $variantNames[$i]
                $vPrice = if ($vn -eq 'Premium') { [int]($promo * 1.35) } else { [int]$promo }
                $sku = "$code-" + ($(if ($vn -eq 'Premium') { 'PRM' } else { 'STD' }))
                if ($Schema.Contains('product_variants')) {
                    $records['product_variants'] += New-RowForSchema 'product_variants' ([ordered]@{
                            id = $variantId; product_id = $productId; code = "$code-$vn"; quantity = 100; sku = $sku; price = $vPrice;
                            barcode = ('893{0:000000000}' -f $variantId); file_name = 'NULL'; file_url = 'NULL'; album = $album;
                            publish = 1; user_id = 1; deleted_at = 'NULL'; created_at = $now; updated_at = $now; uuid = ([guid]::NewGuid().ToString())
                        }) $Schema $now
                }
                if ($Schema.Contains('product_variant_language')) {
                    $records['product_variant_language'] += New-RowForSchema 'product_variant_language' ([ordered]@{
                            id = $variantLangId; product_variant_id = $variantId; language_id = 1; name = "$($p.name) - Gói $vn"; created_at = $now; updated_at = $now
                        }) $Schema $now
                    $variantLangId++
                }
                if ($Schema.Contains('product_variant_attribute')) {
                    $records['product_variant_attribute'] += New-RowForSchema 'product_variant_attribute' ([ordered]@{ product_variant_id = $variantId; attribute_id = ($i + 1); created_at = $now; updated_at = $now }) $Schema $now
                }
                $variantId++
            }
            $productId++
        }

        return $records
    }

    function New-ProductImportDocx([string]$OutputPath, $Schema, $Profile, $Records) {
        $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('product_docx_' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmp -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $tmp '_rels') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $tmp 'word') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $tmp 'word\_rels') -Force | Out-Null

        $sb = New-Object System.Text.StringBuilder
        [void]$sb.Append('<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><w:body>')
        Add-DocxParagraph $sb 'PRODUCT IMPORT DATA - GENERATED FROM BUILD BASE' 'Title'
        Add-DocxParagraph $sb ('Brand/Base: ' + $Profile.brand)
        Add-DocxParagraph $sb ('Detected business type: ' + $Profile.business_type)
        Add-DocxParagraph $sb ('Generated at: ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))
        Add-DocxParagraph $sb 'Ghi chú: SQL schema chỉ dùng để lấy danh sách bảng/cột. Nội dung product được sinh mới theo source/base đang build. File này dùng để import/nhập liệu admin, không lấy dữ liệu sample từ file SQL.'
        Add-DocxParagraph $sb 'Tổng quan bảng sinh dữ liệu' 'Heading1'
        $summaryRows = @(@('Table', 'Fields', 'Rows generated'))
        foreach ($table in $Schema.Keys) { $summaryRows += , @($table, (($Schema[$table]) -join ', '), ([string]$Records[$table].Count)) }
        Add-DocxTable $sb $summaryRows

        foreach ($table in $Schema.Keys) {
            Add-DocxParagraph $sb ("TABLE: $table") 'Heading1'
            Add-DocxParagraph $sb ('Fields: ' + (($Schema[$table]) -join ', '))
            $rows = @(@('Record', 'Field', 'Value'))
            $idx = 1
            foreach ($rec in $Records[$table]) {
                foreach ($field in $Schema[$table]) {
                    $rows += , @([string]$idx, $field, [string]$rec[$field])
                }
                $idx++
            }
            Add-DocxTable $sb $rows
        }
        [void]$sb.Append('<w:sectPr><w:pgSz w:w="16838" w:h="11906" w:orient="landscape"/><w:pgMar w:top="720" w:right="720" w:bottom="720" w:left="720" w:header="360" w:footer="360" w:gutter="0"/></w:sectPr></w:body></w:document>')

        $contentTypes = @'
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
  <Default Extension="xml" ContentType="application/xml"/>
  <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
  <Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>
  <Override PartName="/word/settings.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.settings+xml"/>
</Types>
'@
        $rels = @'
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
</Relationships>
'@
        $docRels = @'
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"/>
'@
        $styles = @'
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
  <w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/><w:rPr><w:sz w:val="18"/><w:szCs w:val="18"/></w:rPr></w:style>
  <w:style w:type="paragraph" w:styleId="Title"><w:name w:val="Title"/><w:rPr><w:b/><w:sz w:val="32"/><w:szCs w:val="32"/></w:rPr></w:style>
  <w:style w:type="paragraph" w:styleId="Heading1"><w:name w:val="heading 1"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:rPr><w:b/><w:sz w:val="24"/><w:szCs w:val="24"/></w:rPr></w:style>
  <w:style w:type="table" w:styleId="TableGrid"><w:name w:val="Table Grid"/><w:tblPr><w:tblBorders><w:top w:val="single" w:sz="4"/><w:left w:val="single" w:sz="4"/><w:bottom w:val="single" w:sz="4"/><w:right w:val="single" w:sz="4"/><w:insideH w:val="single" w:sz="4"/><w:insideV w:val="single" w:sz="4"/></w:tblBorders></w:style>
</w:styles>
'@
        $settings = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:settings xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:zoom w:percent="100"/></w:settings>'

        [System.IO.File]::WriteAllText((Join-Path $tmp '[Content_Types].xml'), $contentTypes, [System.Text.UTF8Encoding]::new($false))
        [System.IO.File]::WriteAllText((Join-Path $tmp '_rels\.rels'), $rels, [System.Text.UTF8Encoding]::new($false))
        [System.IO.File]::WriteAllText((Join-Path $tmp 'word\document.xml'), $sb.ToString(), [System.Text.UTF8Encoding]::new($false))
        [System.IO.File]::WriteAllText((Join-Path $tmp 'word\_rels\document.xml.rels'), $docRels, [System.Text.UTF8Encoding]::new($false))
        [System.IO.File]::WriteAllText((Join-Path $tmp 'word\styles.xml'), $styles, [System.Text.UTF8Encoding]::new($false))
        [System.IO.File]::WriteAllText((Join-Path $tmp 'word\settings.xml'), $settings, [System.Text.UTF8Encoding]::new($false))

        if (Test-Path $OutputPath) { Remove-Item $OutputPath -Force }
        Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
        [System.IO.Compression.ZipFile]::CreateFromDirectory($tmp, $OutputPath)
        Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }

    function Export-GeneratedProductDocx([string]$SrcPath, [string]$StagingPath, [string]$SchemaSqlPath, [string]$ForcedType, [string]$ForcedBrand, [int]$Count, [string]$ResolvedAppUrl) {
        if ($Count -lt 1) { $Count = 8 }
        $schema = Get-ProductSchema $SrcPath $SchemaSqlPath
        $profile = Get-BaseProfile $SrcPath $ForcedType $ForcedBrand $ResolvedAppUrl
        $records = New-ProductGeneratedRecords $schema $profile $Count
        $output = Join-Path $StagingPath 'PRODUCT_IMPORT_DATA.docx'
        New-ProductImportDocx $output $schema $profile $records
        Write-Ok "Đã sinh PRODUCT_IMPORT_DATA.docx từ schema product và base hiện tại."
    }


    try {
        Write-Info ("Running: {0} {1}" -f $File, ($Arguments -join ' '))
        & $File @Arguments
        $code = $LASTEXITCODE
        if ($null -ne $code -and $code -ne 0) {
            throw "Command failed: $File $($Arguments -join ' ') | ExitCode=$code"
        }
    }
    finally {
        Pop-Location
    }
}
try {
    Show-Header

    if (-not $ProjectPath) {
        Write-Host "  👉 Nhập/kéo thả thư mục project Laravel nguồn:" -ForegroundColor Yellow
        $ProjectPath = Read-Host "  > "
    }

    $srcPath = Resolve-ProjectPath $ProjectPath
    if (-not $srcPath -or -not (Test-Path (Join-Path $srcPath 'artisan'))) {
        throw "Đường dẫn không hợp lệ hoặc không phải Laravel project: $ProjectPath"
    }

    if (-not $Target) {
        Write-Divider
        Write-Host "  👉 Chọn target deploy:" -ForegroundColor Yellow
        Write-Host "     [1] Shared Hosting - root rewrite /public | hợp InterData/cPanel hiện tại | mặc định" -ForegroundColor Gray
        Write-Host "     [2] Shared Hosting - DocumentRoot trỏ thẳng vào /public" -ForegroundColor Gray
        Write-Host "     [3] VPS - không đóng vendor, webserver trỏ /public" -ForegroundColor Gray
        $targetChoice = Read-Host "  > Lựa chọn [1-3] (Mặc định: 1)"
        switch ($targetChoice) {
            '2' { $Target = 'shared-public' }
            '3' { $Target = 'vps' }
            default { $Target = 'shared-root' }
        }
    }

    if ($PackageManager -eq 'auto') {
        if (Test-Path (Join-Path $srcPath 'pnpm-lock.yaml')) { $PackageManager = 'pnpm' } else { $PackageManager = 'npm' }
    }

    if (-not $AppUrl -and $Target -ne 'vps') {
        Write-Host "  👉 APP_URL deploy, ví dụ https://bds-24h.khoweb.site" -ForegroundColor Yellow
        $AppUrl = Read-Host "  > APP_URL"
        $AppUrl = $AppUrl.Trim().TrimEnd('/')
    }

    # ------------------------------------------------------------------
    # Hỏi danh sách domain được phép nhúng iframe (nếu chưa truyền tham
    # số -AllowedIframeDomains lúc gọi script). Cho phép để trống - lúc
    # đó middleware sẽ chỉ cho phép 'self' (không cho bất kỳ domain nào
    # khác nhúng iframe, kể cả domain trưng bày của chính bạn).
    # ------------------------------------------------------------------
    if (-not $PSBoundParameters.ContainsKey('AllowedIframeDomains') -and -not $NoPreviewProtection) {
        Write-Divider
        Write-Host "  👉 Domain/subdomain ĐƯỢC PHÉP nhúng iframe trang demo này" -ForegroundColor Yellow
        Write-Host "     (ví dụ cửa hàng trưng bày dùng <iframe> để hiện preview)." -ForegroundColor Gray
        Write-Host "     Nhập nhiều domain cách nhau bằng dấu phẩy, có thể để trống." -ForegroundColor Gray
        Write-Host "     Ví dụ: https://mintstack.vn,https://showcase.mintstack.vn" -ForegroundColor Gray
        $AllowedIframeDomains = Read-Host "  > Domain (Enter để bỏ qua)"
    }

    $allowedDomainList = @()
    if ($AllowedIframeDomains) {
        $allowedDomainList = $AllowedIframeDomains -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' }
    }

    $isShared = ($Target -ne 'vps')
    $projectName = Split-Path $srcPath -Leaf
    $toolDir = $PSScriptRoot
    if (-not $toolDir) { $toolDir = (Get-Location).Path }
    $timestamp = Get-Date -Format 'yyyyMMdd_HHmmss'
    $zipName = "${projectName}_${Target}_${timestamp}.zip"
    $zipPath = Join-Path $toolDir $zipName
    $stagingPath = Join-Path $srcPath '__staging_build'

    Write-Divider
    Write-Host "  Project:   $projectName" -ForegroundColor White
    Write-Host "  Source:    $srcPath" -ForegroundColor White
    Write-Host "  Target:    $Target" -ForegroundColor White
    Write-Host "  Builder:   $PackageManager" -ForegroundColor White
    Write-Host "  APP_URL:   $AppUrl" -ForegroundColor White
    if ($GenerateProductDocx) {
        Write-Host "  Product:   Generate PRODUCT_IMPORT_DATA.docx" -ForegroundColor White
    }
    Write-Host "  Protect:   Preview=$(-not $NoPreviewProtection) | AssetMinify=$(-not $NoAssetObfuscation)" -ForegroundColor White
    if ($allowedDomainList.Count -gt 0) {
        Write-Host "  Iframe OK: $($allowedDomainList -join ', ')" -ForegroundColor White
    }
    else {
        Write-Host "  Iframe OK: (không có - mọi domain ngoài sẽ bị chặn nhúng iframe)" -ForegroundColor White
    }
    Write-Host "  Output:    $zipPath" -ForegroundColor White
    Write-Divider

    Ensure-Command 'php' 'Cài PHP CLI hoặc thêm PHP vào PATH.'
    if (-not $SkipFrontendBuild) {
        Ensure-Command 'node' 'Cài Node.js LTS.'
        if ($PackageManager -eq 'npm') { Ensure-Command 'npm' 'Cài Node.js LTS để có npm.' }
        if ($PackageManager -eq 'pnpm') { Ensure-Command 'pnpm' 'Cài pnpm: npm i -g pnpm' }
    }
    if ($isShared) { Ensure-Command 'composer' 'Shared Hosting cần build vendor ở local: cài Composer.' }
    Ensure-Command 'robocopy' 'Script này cần chạy trên Windows PowerShell.'

    if (-not (Test-Path (Join-Path $srcPath 'composer.json'))) { throw "Thiếu composer.json." }
    if (-not (Test-Path (Join-Path $srcPath 'public'))) { throw "Thiếu thư mục public." }

    # ============================================================
    # PHÂN TÍCH ASSET TRƯỚC BUILD
    # ============================================================
    $preBuildAnalysis = Test-PreBuildAssets $srcPath

    $assetProtectionStats = $null
    $middlewareInjected = $false
    $buildInfoText = ''
    $buildInfoPath = Join-Path $toolDir ("${projectName}_${Target}_${timestamp}_BUILD_INFO.txt")

    Write-Step '1' 'Chuẩn bị dependency local'
    if ($isShared) {
        $vendorAutoload = Join-Path $srcPath 'vendor\autoload.php'
        if (-not (Test-Path $vendorAutoload)) {
            Write-Warn "Chưa có vendor/autoload.php. Đang chạy composer install cho shared hosting..."
            Invoke-Checked 'composer' @('install', '--no-dev', '--optimize-autoloader', '--no-interaction') $srcPath
        }
        else {
            Write-Ok "vendor/autoload.php đã có sẵn."
        }
    }

    if (-not $SkipFrontendBuild -and (Test-Path (Join-Path $srcPath 'package.json'))) {
        Write-Step '2' 'Build frontend assets'

        if ($PackageManager -eq 'pnpm') {
            if (-not (Test-Path (Join-Path $srcPath 'node_modules'))) {
                $installArgs = @('install')
                if (Test-Path (Join-Path $srcPath 'pnpm-lock.yaml')) { $installArgs += '--frozen-lockfile' }
                Invoke-Checked 'pnpm' $installArgs $srcPath
            }
        }
        else {
            if (-not (Test-Path (Join-Path $srcPath 'node_modules'))) {
                if (Test-Path (Join-Path $srcPath 'package-lock.json')) {
                    Invoke-Checked 'npm' @('ci') $srcPath
                }
                else {
                    Invoke-Checked 'npm' @('install') $srcPath
                }
            }
        }

        $viteConfigName = ''
        $viteConfigExt = ''
        $viteConfigs = @('vite.config.ts', 'vite.config.js', 'vite.config.mjs', 'vite.config.cjs')
        foreach ($cfg in $viteConfigs) {
            if (Test-Path (Join-Path $srcPath $cfg)) {
                $viteConfigName = $cfg
                $viteConfigExt = $cfg.Substring($cfg.LastIndexOf('.') + 1)
                break
            }
        }

        if ($viteConfigName) {
            $previewConfigName = "vite.config.preview.$viteConfigExt"
            $previewConfigPath = Join-Path $srcPath $previewConfigName

            # SỬA LỖI (Bug 3): bản cũ đặt esbuild.drop = ['console', 'debugger'],
            # tức là xoá TOÀN BỘ console.* trong JS build ra. Một số dự án dùng
            # console.error()/console.warn() để trigger xử lý lỗi thực sự (không
            # chỉ log), xoá đi làm vỡ logic của chính dự án đó dù JS không báo
            # lỗi syntax nào. Nay CHỈ xoá 'debugger' - vẫn giữ nguyên console.*.
            $vitePreviewContent = @"
import { defineConfig } from 'vite';
import originalConfig from './$viteConfigName';

export default defineConfig(async (env) => {
    const resolved = originalConfig && originalConfig.default ? originalConfig.default : originalConfig;
    const config = typeof resolved === 'function' ? await resolved(env) : resolved;
    if (!config.build) config.build = {};
    config.build.sourcemap = false;
    config.build.minify = 'esbuild';
    config.build.chunkSizeWarningLimit = 1600;
    if (!config.build.rollupOptions) config.build.rollupOptions = {};
    const origOutput = config.build.rollupOptions.output || {};
    if (Array.isArray(origOutput)) {
        config.build.rollupOptions.output = origOutput.map(out => ({
            ...out,
            entryFileNames: 'assets/[name]-[hash].js',
            chunkFileNames: 'assets/[name]-[hash].js',
            assetFileNames: 'assets/[name]-[hash][extname]'
        }));
    } else {
        config.build.rollupOptions.output = {
            ...origOutput,
            entryFileNames: 'assets/[name]-[hash].js',
            chunkFileNames: 'assets/[name]-[hash].js',
            assetFileNames: 'assets/[name]-[hash][extname]'
        };
    }
    if (!config.esbuild) config.esbuild = {};
    config.esbuild.drop = ['debugger'];
    return config;
});
"@
            try {
                [System.IO.File]::WriteAllText($previewConfigPath, $vitePreviewContent, [System.Text.UTF8Encoding]::new($false))
                Write-Ok "Đã tạo cấu hình Vite preview: $previewConfigName"

                if ($PackageManager -eq 'pnpm') {
                    Invoke-Checked 'pnpm' @('exec', 'vite', 'build', '--config', $previewConfigName) $srcPath
                }
                else {
                    Invoke-Checked 'npx' @('vite', 'build', '--config', $previewConfigName) $srcPath
                }
                Write-Ok "Build Vite production thành công với preview config."
            }
            finally {
                if (Test-Path $previewConfigPath) {
                    Remove-Item $previewConfigPath -Force -ErrorAction SilentlyContinue
                }
            }
        }
        else {
            Write-Warn "Không tìm thấy file vite.config.*. Tiến hành build mặc định..."
            if ($PackageManager -eq 'pnpm') {
                Invoke-Checked 'pnpm' @('run', 'build') $srcPath
            }
            else {
                Invoke-Checked 'npm' @('run', 'build') $srcPath
            }
        }
    }
    else {
        Write-Warn "Bỏ qua build frontend."
    }

    Write-Step '3' 'Copy source sạch sang staging'
    Copy-ToStaging $srcPath $stagingPath $isShared
    Clean-LaravelRuntime $stagingPath
    Ensure-StandardPublicHtaccess $stagingPath

    Write-Step '4' 'Chuẩn hóa gói deploy'
    $cookieName = ''
    $cookieSecret = ''
    if (-not $NoPreviewProtection) {
        # Sinh khoá cookie bảo vệ asset TRƯỚC khi ghi .env, để cùng 1 khoá
        # được dùng nhất quán giữa .env (middleware đọc) và .htaccess
        # (Apache đọc) - đây là điểm mấu chốt khiến 2 lớp khớp nhau.
        $cookieName = 'pv_guard_' + (Get-Random -Minimum 100000 -Maximum 999999)
        $cookieSecret = New-PreviewCookieSecret
    }

    if ($isShared) {
        Create-DeployEnv $srcPath $stagingPath $AppUrl $cookieName $cookieSecret
    }
    else {
        Remove-Item (Join-Path $stagingPath '.env') -Force -ErrorAction SilentlyContinue
    }

    if ($Target -eq 'shared-root') {
        Create-RootRewriteHtaccess $stagingPath
    }

    if (-not $NoPreviewProtection) {
        Write-PreviewConfigFile $stagingPath $cookieName $allowedDomainList
        Write-PreviewMiddlewareFile $stagingPath
        $middlewareInjected = Inject-PreviewMiddleware $stagingPath
        # BẮT BUỘC: exclude cookie khỏi EncryptCookies TRƯỚC khi guard asset
        Inject-EncryptCookiesExclude $stagingPath $cookieName

        if ($middlewareInjected) {
            # Middleware inject thành công -> đặt .htaccess cookie-guard bình thường
            $null = Protect-StaticAssetFolders $srcPath $stagingPath $cookieName $cookieSecret
        }
        else {
            # Middleware inject THẤT BẠI -> dùng fallback cookie mechanism
            # và VẪN đặt .htaccess cookie-guard (vì fallback sẽ set cookie
            # qua auto_prepend_file, đảm bảo cookie luôn có trên mọi request HTML)
            Write-Warn "Sử dụng fallback cookie mechanism (auto_prepend_file) thay vì middleware."
            Create-FallbackCookieMechanism $stagingPath $cookieName $cookieSecret $Target
            $null = Protect-StaticAssetFolders $srcPath $stagingPath $cookieName $cookieSecret
        }
    }
    else {
        Write-Warn "Bỏ qua PreviewProtection (asset CSS/JS/ảnh sẽ KHÔNG được bảo vệ, lộ công khai như bình thường)."
    }

    if ($GenerateProductDocx) {
        Write-Step '5' 'Sinh DOCX dữ liệu product theo base'
        Export-GeneratedProductDocx $srcPath $stagingPath $ProductSchemaSql $ProductBusinessType $ProductBrandName $ProductSampleCount $AppUrl
    }

    if (-not $NoAssetObfuscation) {
        Write-Step '5.5' 'Minify/Obfuscate preview assets (chỉ trong public/)'
        # SỬA LỖI (Bug 1 + Bug 2): truyền $toolDir để script Node tìm được
        # javascript-obfuscator nếu nó được cài cạnh chính build-tool.ps1,
        # và fallback "file tăng size >5x" nay dùng chung 1 tham chiếu
        # module thay vì gọi vào biến ngoài phạm vi (từng gây crash âm
        # thầm và bỏ qua obfuscate cho các file JS nhỏ).
        $assetProtectionStats = Protect-PreviewAssets $stagingPath $toolDir
    }
    else {
        Write-Warn "Bỏ qua minify assets."
    }

    Create-Readme $stagingPath $Target $AppUrl

    # ============================================================
    # KIỂM TRA ASSET SAU BUILD - ĐẢM BẢO KHÔNG MẤT FILE
    # ============================================================
    Write-Step '5.8' 'Kiểm tra toàn vẹn asset sau build'
    $postBuildIssues = New-Object System.Collections.Generic.List[string]

    # Kiểm tra public/build/ tồn tại và có file
    $stagingBuildDir = Join-Path $stagingPath 'public\build'
    if (Test-Path $stagingBuildDir) {
        $buildFiles = Get-ChildItem -Path $stagingBuildDir -Recurse -File -ErrorAction SilentlyContinue
        $buildCss = ($buildFiles | Where-Object { $_.Extension -in @('.css') }).Count
        $buildJs = ($buildFiles | Where-Object { $_.Extension -eq '.js' }).Count
        Write-Ok "public/build/: $buildCss CSS, $buildJs JS files"
        if ($buildCss -eq 0 -and $buildJs -eq 0) {
            $postBuildIssues.Add("public/build/ tồn tại nhưng KHÔNG có file CSS/JS nào!")
        }
    }
    else {
        $postBuildIssues.Add("public/build/ KHÔNG tồn tại trong staging!")
    }

    # Kiểm tra các thư mục asset quan trọng
    $criticalDirs = @('public\frontend', 'public\backend')
    foreach ($dir in $criticalDirs) {
        $fullPath = Join-Path $stagingPath $dir
        if (Test-Path $fullPath) {
            $files = Get-ChildItem -Path $fullPath -Recurse -File -ErrorAction SilentlyContinue
            $cssCount = ($files | Where-Object { $_.Extension -in @('.css', '.scss') }).Count
            $jsCount = ($files | Where-Object { $_.Extension -eq '.js' }).Count
            Write-Ok "$dir/: $cssCount CSS, $jsCount JS files"
        }
        else {
            Write-Info "$dir/ không tồn tại (OK nếu dự án không dùng)"
        }
    }

    # Kiểm tra .htaccess cookie-guard đã đặt đúng
    if (-not $NoPreviewProtection) {
        $htaccessCount = (Get-ChildItem -Path $stagingPath -Filter '.htaccess' -Recurse -File -ErrorAction SilentlyContinue).Count
        Write-Ok "Đã đặt $htaccessCount file .htaccess cookie-guard"
    }

    # Kiểm tra preview-cookie.php fallback
    if (-not $NoPreviewProtection -and -not $middlewareInjected) {
        $fallbackCookie = Join-Path $stagingPath 'preview-cookie.php'
        if (Test-Path $fallbackCookie) {
            Write-Ok "Fallback cookie mechanism đã sẵn sàng (preview-cookie.php)"
        }
        else {
            $postBuildIssues.Add("Middleware injection thất bại NHƯNG preview-cookie.php không tồn tại!")
        }
    }

    if ($postBuildIssues.Count -gt 0) {
        Write-Warn "Phát hiện $($postBuildIssues.Count) vấn đề sau build:"
        foreach ($issue in $postBuildIssues) {
            Write-Warn "  - $issue"
        }
    }
    else {
        Write-Ok "Kiểm tra asset: Tất cả file quan trọng đều có mặt."
    }

    $smartProductName = Get-SmartProductName -FolderLeaf (Split-Path $srcPath -Leaf) -BusinessType $ProductBusinessType
    $adminCredentials = Get-DefaultAdminCredentials -SrcPath $srcPath

    $buildInfoText = New-BuildInfoText `
        -ProjectName $projectName `
        -SmartProductName $smartProductName `
        -SrcPath $srcPath `
        -Target $Target `
        -PackageManager $PackageManager `
        -AppUrl $AppUrl `
        -ZipName $zipName `
        -ZipPath $zipPath `
        -IsShared $isShared `
        -SkipFrontendBuild $SkipFrontendBuild `
        -PreviewProtectionEnabled (-not $NoPreviewProtection) `
        -MiddlewareInjected $middlewareInjected `
        -AssetMinifyEnabled (-not $NoAssetObfuscation) `
        -AssetStats $assetProtectionStats `
        -AllowedIframeDomains $allowedDomainList `
        -AdminCredentials $adminCredentials

    Write-BuildInfoFile (Join-Path $stagingPath 'BUILD_INFO.txt') $buildInfoText
    Write-Ok "Đã tạo BUILD_INFO.txt trong gói zip."

    Write-Step '6' 'Nén ZIP'
    if (Test-Path $zipPath) { Remove-Item $zipPath -Force }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [System.IO.Compression.ZipFile]::CreateFromDirectory($stagingPath, $zipPath)
    $zipSizeMB = [Math]::Round(((Get-Item $zipPath).Length / 1MB), 2)
    Write-BuildInfoFile $buildInfoPath $buildInfoText

    Remove-Item $stagingPath -Recurse -Force -ErrorAction SilentlyContinue

    Write-Divider
    Write-Host "  HOÀN THÀNH BUILD" -ForegroundColor Green
    Write-Host "  SẢN PHẨM:   $smartProductName" -ForegroundColor Green
    Write-Host "  ZIP:        $zipPath" -ForegroundColor Green
    Write-Host "  BUILD INFO: $buildInfoPath" -ForegroundColor Green
    Write-Host "  Size:       $zipSizeMB MB" -ForegroundColor Green
    Write-Divider
    if ($adminCredentials -and $adminCredentials.Count -gt 0) {
        Write-Host "  🔑 Tài khoản Admin mặc định:" -ForegroundColor Yellow
        foreach ($c in $adminCredentials) {
            Write-Host "    - Email: $($c.Email) | Mật khẩu: $($c.Password)" -ForegroundColor Cyan
        }
        Write-Divider
    }

    if (-not $NoPreviewProtection) {
        Write-Host "  🔒 Bảo vệ Preview đã bật:" -ForegroundColor Yellow
        Write-Host "    - Asset CSS/JS/ảnh: chặn 403 nếu thiếu cookie hợp lệ (ảnh luôn được phép, không phân biệt hoa/thường đuôi file)" -ForegroundColor Cyan
        if ($allowedDomainList.Count -gt 0) {
            Write-Host "    - Cho phép nhúng iframe từ: $($allowedDomainList -join ', ')" -ForegroundColor Cyan
        }
        else {
            Write-Host "    - KHÔNG domain nào được nhúng iframe (kể cả domain trưng bày của bạn nếu có)" -ForegroundColor Red
        }
        Write-Divider
    }

    if ($Target -eq 'shared-root') {
        Write-Host "  Deploy InterData/cPanel:" -ForegroundColor Yellow
        Write-Host "    1. Upload ZIP vào /home/user/bds-24h.khoweb.site"
        Write-Host "    2. Extract ngay tại đó"
        Write-Host "    3. Giữ Document Root hiện tại là /bds-24h.khoweb.site hoặc đổi sang /bds-24h.khoweb.site/public đều được"
        Write-Host "    4. Nếu giữ root: .htaccess root tự rewrite vào /public"
        Write-Host "    5. Sửa .env DB nếu cần, rồi Run AutoSSL (bắt buộc cho cookie bảo vệ asset)"
    }
    elseif ($Target -eq 'shared-public') {
        Write-Host "  Deploy InterData/cPanel:" -ForegroundColor Yellow
        Write-Host "    1. Extract ZIP vào /home/user/bds-24h.khoweb.site"
        Write-Host "    2. Document Root phải là /bds-24h.khoweb.site/public"
        Write-Host "    3. Sửa .env DB nếu cần, rồi Run AutoSSL (bắt buộc cho cookie bảo vệ asset)"
    }
    else {
        Write-Host "  Deploy VPS:" -ForegroundColor Yellow
        Write-Host "    1. Extract ZIP trên VPS"
        Write-Host "    2. composer install --no-dev --optimize-autoloader"
        Write-Host "    3. Tạo .env và trỏ Nginx/Apache DocumentRoot vào /public"
        Write-Host "    4. LƯU Ý: Nginx KHÔNG đọc .htaccess - cần tự cấu hình location block tương đương để cookie-guard hoạt động (xem DEPLOY_README.txt)"
    }

    Pause-End
}
catch {
    Write-Fail $_.Exception.Message
    if ($stagingPath -and (Test-Path $stagingPath)) {
        Remove-Item $stagingPath -Recurse -Force -ErrorAction SilentlyContinue
    }
    Pause-End
    exit 1
}