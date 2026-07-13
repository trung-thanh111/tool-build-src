# Preview Build Toolkit

Tool build va dong goi ban demo cho project Laravel 10 + Vite. Muc tieu la tao mot file zip sach de deploy len server demo, co san lop bao ve frontend va khong lam ban source local bi thay doi sau khi build.

## Nen chay cach nao?

Dung `build-n-zip.ps1` o thu muc nay.

Day la luong toi uu nhat vi tool tu lam du cac viec:

1. Backup file local can dung.
2. Inject middleware bao ve preview.
3. Tao `vite.config.preview.js`.
4. Build Vite production, tat sourcemap, drop `console` va `debugger`.
5. Copy source sang staging, loai bo thu muc nang/nhay cam.
6. Tao file zip deploy.
7. Don staging va khoi phuc source local ve trang thai ban dau.

Khong can chay them `demo-source\1-build-demo.ps1` neu da dung `build-n-zip.ps1`.

## Dieu kien truoc khi build

May local can co:

- Windows PowerShell 5.1 tro len.
- PHP dung version voi project Laravel.
- Composer.
- Node.js va npm.
- pnpm neu ban muon chon build bang pnpm.
- Project Laravel co `artisan`, `app\Http\Kernel.php`, `vite.config.js`, `package.json`.

Project nen build duoc binh thuong truoc:

```powershell
cd D:\duong-dan\project-laravel
php artisan config:clear
npm install
npm run build
```

Neu deploy len InterData/shared hosting khong co CLI, local cung phai co san `vendor`:

```powershell
composer install --no-dev --optimize-autoloader
```

Neu project da build Vite binh thuong thi tool nay moi nen duoc dung de tao ban preview.

## Cach chay nhanh

Mo PowerShell tai thu muc tool:

```powershell
cd D:\Workspace\tool\tool-build-src
```

Chay build va dong zip:

```powershell
powershell -ExecutionPolicy Bypass -File .\build-n-zip.ps1 "D:\duong-dan\project-laravel"
```

Hoac chay file `.bat`:

```powershell
.\build-n-zip.bat "D:\duong-dan\project-laravel"
```

Neu khong truyen duong dan project, tool se hoi de ban nhap hoac keo tha folder Laravel vao terminal.

## Lua chon khi tool hoi

### Package Manager

```text
[1] npm
[2] pnpm
```

Khuyen nghi:

- Chon `1` neu project dang dung `package-lock.json` hoac build bang npm.
- Chon `2` neu project dang dung `pnpm-lock.yaml`.

Luu y khi chon pnpm: tool co the don `node_modules` va `package-lock.json` cu de tranh xung dot npm/pnpm.

### Moi truong deploy

```text
[1] VPS / Dedicated Server
[2] Shared Hosting
```

Khuyen nghi:

- Chon `1` neu ban cau hinh Nginx/Apache va tro DocumentRoot vao `/public`.
- Chon `2` neu up len cPanel/DirectAdmin/InterData/public_html va khong co Terminal/SSH tren hosting. Goi zip se giu `vendor` neu local co san.

## Output sau khi build

File zip se nam cung thu muc voi tool:

```text
D:\Workspace\tool\tool-build-src\<ten-project>_preview_vps_yyyyMMdd_HHmmss.zip
D:\Workspace\tool\tool-build-src\<ten-project>_preview_hosting_yyyyMMdd_HHmmss.zip
```

Trong zip khong co:

- `.git`
- `.github`
- `.idea`
- `.vscode`
- `node_modules`
- `.env`
- database local nhu `*.sqlite`, `*.db`
- file backup/tam cua preview builder

Rieng `vendor`:

- VPS: loai `vendor` de zip nhe, sau do chay Composer tren server.
- Shared Hosting: giu `vendor` trong zip de upload len hosting khong can CLI.

Trong zip co san:

- source Laravel can deploy
- `public/build` da build Vite
- `config/preview.php`
- `app\Http\Middleware\PreviewProtection.php`
- `.env.example` da them bien preview
- `.htaccess` root neu chon Shared Hosting

## Deploy len VPS

Upload zip len VPS, giai nen vao thu muc project demo.

Cau hinh web server tro vao:

```text
<project>/public
```

Trong thu muc project tren VPS, chay:

```bash
composer install --no-dev --optimize-autoloader
cp .env.example .env
php artisan key:generate
php artisan storage:link
php artisan config:clear
php artisan route:clear
php artisan view:clear
php artisan config:cache
```

Sua `.env` tren server:

```env
APP_ENV=production
APP_DEBUG=false
APP_URL=https://demo-domain-cua-ban.test

PREVIEW_SHOWCASE_DOMAIN=https://localhost
PREVIEW_SECRET_KEY=preview-build-temp-key
PREVIEW_PROTECTION_ENABLED=true
```

Neu co database demo thi cau hinh them `DB_*` nhu project Laravel binh thuong.

## Deploy len Shared Hosting khong co CLI, vi du InterData

Day la luong danh cho hosting chi co File Manager, khong co Terminal/SSH. Tat ca lenh Composer/Artisan neu can se chay o may local, khong chay tren InterData.

Khi chay tool, chon:

```text
[2] Shared Hosting
```

Truoc khi build, may local phai co `vendor`:

```powershell
cd D:\duong-dan\project-laravel
composer install --no-dev --optimize-autoloader
```

Lenh Composer nay chay o may local, khong phai tren hosting.

Sau khi build xong, upload zip vao thu muc goc domain/subdomain, thuong la:

```text
public_html
```

Giai nen truc tiep tai do. Tool da tao `.htaccess` o root de rewrite request vao `/public`, nen khong can cau hinh DocumentRoot tren hosting.

Tren hosting khong can chay:

```text
composer install --no-dev --optimize-autoloader
php artisan key:generate
```

Tao `.env` bang File Manager:

1. Copy `.env.example` thanh `.env`.
2. Sua `APP_URL` thanh domain demo.
3. Dien DB hosting vao `DB_DATABASE`, `DB_USERNAME`, `DB_PASSWORD`, `DB_HOST`.
4. Dien `APP_KEY`.
5. Dam bao `APP_DEBUG=false`.
6. Dam bao `PREVIEW_PROTECTION_ENABLED=true`.

`APP_KEY` co 2 cach, deu lam tu local:

- Lay tu `.env` local neu day la ban demo copy tu project local.
- Hoac tao o may local bang:

```powershell
php artisan key:generate --show
```

Sau do paste gia tri do vao `.env` tren hosting.

Neu hosting bi loi storage symlink, upload/copy file public storage vao:

```text
public/storage
```

## Cach kiem tra sau deploy

Mo domain demo va kiem tra:

1. Trang load binh thuong, CSS/JS khong loi.
2. View source khong thay sourcemap.
3. Thu F12, Ctrl+Shift+I, chuot phai: bi chan.
4. Thu submit form hoac request POST/PUT/DELETE: bi chan o preview.
5. Header co `X-Robots-Tag: noindex, nofollow, noarchive`.
6. `APP_DEBUG=false`.

Co the kiem tra header bang:

```bash
curl -I https://demo-domain-cua-ban.test
```

## Source local co bi doi khong?

Voi `build-n-zip.ps1`, sau khi chay xong tool se tu khoi phuc:

- `app\Http\Kernel.php`
- `.env`
- `config\preview.php`
- `app\Http\Middleware\PreviewProtection.php`
- `vite.config.preview.js`
- `public\.htaccess.preview`
- `__staging_build`

Neu build bi loi giua chung, script cung se rollback cac file local da inject.

Luu y: `public\build` la output build Vite cua project. Neu project cua ban co track `public\build` trong git va muon quay lai trang thai cu, dung git diff de kiem tra rieng phan nay.

## Khi nao dung demo-source\1-build-demo.ps1?

Chi dung luong nay khi ban muon tu build trong project Laravel roi tu nen source thu cong.

Chay tu root project Laravel:

```powershell
powershell -ExecutionPolicy Bypass -File tool-build-src\demo-source\1-build-demo.ps1
```

Sau khi da nen/upload xong, phai chay cleanup tu root project Laravel:

```powershell
powershell -ExecutionPolicy Bypass -File tool-build-src\demo-source\2-clean-demo.ps1
```

Neu muc tieu la build de deploy demo nhanh va on dinh, khong nen dung luong thu cong nay. Dung `build-n-zip.ps1`.

## Showcase Source

`showcase-source` dung cho trang gioi thieu danh muc giao dien, khac voi demo source.

Cai showcase vao project Laravel:

1. Copy toan bo file trong `tool-build-src\showcase-source\` vao root project.
2. Them bien tu `.env.preview.example` vao `.env`.
3. Dam bao `PREVIEW_SECRET_KEY` giong voi demo.
4. Them route showcase neu installer chua tu them.
5. Chay:

```powershell
.\install-showcase.bat
```

Test:

```text
/xem-giao-dien/1
```

Go showcase:

```powershell
.\cleanup-showcase.bat
```

## Loi thuong gap

### Bao thieu `artisan`

Duong dan truyen vao khong phai root Laravel project.

Dung:

```powershell
powershell -ExecutionPolicy Bypass -File .\build-n-zip.ps1 "D:\project\laravel-root"
```

Khong tro vao `public`, `resources`, hay thu muc cha.

### Bao thieu `app\Http\Kernel.php`

Tool nay dang thiet ke cho Laravel 10 style. Neu project Laravel 11 khong co Kernel.php, can cap nhat tool theo bootstrap middleware moi truoc khi dung.

### Vite build fail

Chay thu trong project:

```powershell
npm run build
```

Sua loi JS/CSS/Sass/Vite truoc, sau do chay lai builder.

### pnpm loi

Neu project khong dung pnpm tu dau, chon npm. Neu muon chuyen sang pnpm, nen commit/backup project truoc vi tool co the xoa `node_modules` va `package-lock.json` khi chon pnpm.

### Server trang trang hoac 500 tren VPS

Neu la VPS co CLI, kiem tra:

```bash
php artisan config:clear
php artisan route:clear
php artisan view:clear
chmod -R 775 storage bootstrap/cache
```

Kiem tra `.env`:

```env
APP_DEBUG=false
APP_URL=https://domain-demo
```

Va xem log:

```text
storage/logs/laravel.log
```

### Server trang trang hoac 500 tren InterData/shared hosting

Khong chay cac lenh `php artisan` tren hosting neu hosting khong co CLI. Kiem tra bang File Manager:

1. Zip da co thu muc `vendor` va file `vendor/autoload.php`.
2. Da copy `.env.example` thanh `.env`.
3. `.env` co `APP_KEY=base64:...`.
4. `.env` co `APP_URL` dung domain/subdomain demo.
5. `.env` co DB hosting dung: `DB_HOST`, `DB_DATABASE`, `DB_USERNAME`, `DB_PASSWORD`.
6. `APP_DEBUG=false`.
7. Thu muc `storage` va `bootstrap/cache` co quyen ghi neu hosting cho phep chmod.
8. File `.htaccess` o root da ton tai neu chon Shared Hosting.

Neu van loi, bat tam:

```env
APP_DEBUG=true
```

Reload trang de xem loi, sua xong doi lai:

```env
APP_DEBUG=false
```

## Ket luan van hanh

Lenh nen dung moi lan truoc khi deploy demo:

```powershell
cd D:\Workspace\tool\tool-build-src
powershell -ExecutionPolicy Bypass -File .\build-n-zip.ps1 "D:\duong-dan\project-laravel"
```

Neu chon VPS, upload zip roi chay Composer/Artisan tren VPS theo muc Deploy VPS.

Neu chon Shared Hosting/InterData, upload zip, giai nen, tao/sua `.env` bang File Manager. Khong chay Composer/Artisan tren hosting. Khong can chay them script cleanup rieng khi dung `build-n-zip.ps1`.
