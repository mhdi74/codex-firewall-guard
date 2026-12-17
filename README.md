# Codex Firewall Guard 🛡️

[![Windows](https://img.shields.io/badge/OS-Windows%2010%2F11-blue)](#)
[![PowerShell](https://img.shields.io/badge/PowerShell-5.1%2B-5391FE)](#)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

راه‌حل خودکار برای جلوگیری از نشت آی‌پی مستقیم (اینترنت بدون تانل) در اپلیکیشن دسکتاپ **OpenAI Codex** روی ویندوز.

این ابزار با ساخت رول‌های **Windows Firewall** روی کارت‌های شبکهٔ فیزیکی (`Wi-Fi`، `Ethernet`، `Bluetooth`) باعث می‌شود Codex هیچ‌وقت خارج از تانل VPN (مثل `sing-tun` / `throne-tun` / `Wintun` / `WireGuard` / `TAP`) به اینترنت وصل نشود — و هر بار که Codex آپدیت شود و مسیر فایل اجرایی آن تغییر کند، رول‌ها را به‌صورت خودکار به‌روزرسانی می‌کند.

---

## چرا به این ابزار نیاز داریم؟

اپلیکیشن دسکتاپ OpenAI Codex دو چالش برای فایروال ویندوز دارد:
1. **مسیر پویا در هر آپدیت:** پکیج Microsoft Store / MSIX در `C:\Program Files\WindowsApps\OpenAI.Codex_<version>_...` نصب می‌شود و باینری‌های پس‌زمینه هم در پوشه‌های هش‌شده زیر `%LOCALAPPDATA%\OpenAI\Codex\bin\<hash>\` قرار می‌گیرند. از آنجا که فایروال ویندوز از Wildcard (`*`) پشتیبانی نمی‌کند، رول دستی بعد از اولین آپدیت از کار می‌افتد.
2. **منطق Block در فایروال ویندوز:** در Windows Firewall رول `Block` همیشه بر `Allow` اولویت دارد. بنابراین به‌جای بلاک‌کردن همه‌چیز، باید فقط کارت‌های شبکهٔ مستقیم/فیزیکی را بلاک کرد تا ترافیک فقط از اینترفیس تانل (TUN/VPN) و `Loopback` (`127.0.0.1`) عبور کند.

---

## چطور کار می‌کند؟

- **اسکریپت همگام‌سازی (`Sync-CodexFirewall.ps1`):**
  - تمام فایل‌های `.exe` مربوط به Codex را در این مسیرها به‌صورت خودکار پیدا می‌کند:
    - `C:\Program Files\WindowsApps\OpenAI.Codex_*`
    - `C:\Users\*\AppData\Local\OpenAI\Codex\`
    - `C:\Users\*\.cache\codex-runtimes\codex-primary-runtime\dependencies\node\bin\node.exe`
  - کارت‌های شبکهٔ فیزیکی (`Get-NetAdapter -Physical`) و `Bluetooth Network Connection` را شناسایی می‌کند و برای همهٔ آن‌ها رول **Outbound Block** در گروه `Codex-TunnelOnly-Guard` می‌سازد (در حالی که تمام اینترفیس‌های VPN/TUN مثل `sing-tun`، `Wintun`، `WireGuard`، `TAP-Windows` و `Loopback` آزاد می‌مانند).
  - رول‌های نسخه‌های قدیمی را پاک و رول‌های جدید را جایگزین می‌کند.

- **تسک زمان‌بندی‌شده (`\CodexFirewallGuard-Sync`):**
  - با سطح دسترسی `NT AUTHORITY\SYSTEM` و بدون پنجرهٔ مزاحم اجرا می‌شود.
  - در این زمان‌ها به‌صورت خودکار رول‌ها را همگام‌سازی می‌کند:
    - بلافاصله پس از آپدیت پکیج‌های MSIX/Store (روی Event ID `400` از `Microsoft-Windows-AppXDeploymentServer/Operational`)
    - هر ۵ دقیقه یک‌بار
    - هنگام روشن شدن سیستم و ورود به ویندوز

---

## نصب سریع (Quick Start)

۱. ریپو را کلون یا دانلود کنید:
```powershell
git clone https://github.com/mhdi74/codex-firewall-guard.git
cd codex-firewall-guard
```

۲. پنجرهٔ **PowerShell** را با دسترسی **Run as Administrator** باز کنید و دستور نصب را بزنید:
```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Install-CodexFirewallGuard.ps1
```

این اسکریپت:
- `Sync-CodexFirewall.ps1` را در `C:\ProgramData\CodexFirewallGuard\` کپی می‌کند.
- همان لحظه رول‌های فایروال را می‌سازد و گزارش آن را در `C:\ProgramData\CodexFirewallGuard\install-result.txt` ذخیره می‌کند.
- تسک خودکار `\CodexFirewallGuard-Sync` را در Task Scheduler ثبت می‌کند.

---

## دستورهای پرکاربرد (Run as Administrator)

### دیدن لیست رول‌های فعال
```powershell
Get-NetFirewallRule -Group 'Codex-TunnelOnly-Guard' |
  Select-Object DisplayName, Enabled, Action |
  Sort-Object DisplayName |
  Format-Table -AutoSize
```

### اجرای دستی همگام‌سازی
```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\ProgramData\CodexFirewallGuard\Sync-CodexFirewall.ps1"
```

### دیدن لاگ تغییرات
```powershell
Get-Content "C:\ProgramData\CodexFirewallGuard\sync.log" -Tail 30
```

### غیرفعال / فعال کردن موقت محافظ (بدون حذف)
```powershell
# غیرفعال کردن موقت
Disable-NetFirewallRule -Group 'Codex-TunnelOnly-Guard'

# فعال کردن مجدد
Enable-NetFirewallRule -Group 'Codex-TunnelOnly-Guard'
```

### حذف کامل
```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Uninstall-CodexFirewallGuard.ps1
```

---

## تست و عیب‌یابی

### تست عملکرد Kill-Switch
۱. تانل VPN (مثلاً `throne-tun` یا TUN mode در کلاینت VPN) را خاموش کنید.
۲. در Codex یک درخواست بفرستید؛ باید بلافاصله خطای اتصال نمایش داده شود و هیچ ترافیکی از کارت شبکهٔ مستقیم خارج نشود.
۳. تانل را روشن کنید و **Retry** بزنید؛ اتصال باید مجدداً برقرار شود.

### نکتهٔ مهم دربارهٔ IPv6 روی Wi-Fi
اگر با وجود روشن بودن تانل، Codex کند بود یا خطای تایم‌اوت ۱۰ ثانیه‌ای داد، ممکن است مودم شما روت IPv6 (`::/0`) روی `Wi-Fi` اعلام کند در حالی که تانل شما فقط IPv4 دارد. در این حالت بسته‌های IPv6 به سمت `Wi-Fi` رفته و توسط فایروال بی‌صدا دراپ می‌شوند. برای رفع این تاخیر می‌توانید IPv6 را روی کارت `Wi-Fi` غیرفعال کنید:

```powershell
# غیرفعال کردن IPv6 روی Wi-Fi (Run as Administrator)
Disable-NetAdapterBinding -Name "Wi-Fi" -ComponentID ms_tcpip6

# برگرداندن IPv6 روی Wi-Fi در صورت نیاز
Enable-NetAdapterBinding -Name "Wi-Fi" -ComponentID ms_tcpip6
```

---

## ساختار فایل‌ها

| فایل | توضیح |
|---|---|
| `Sync-CodexFirewall.ps1` | اسکریپت اصلی شناسایی مسیرهای Codex و همگام‌سازی رول‌های فایروال |
| `Install-CodexFirewallGuard.ps1` | نصب اسکریپت در `ProgramData`، اعمال فوری رول‌ها و ثبت تسک خودکار |
| `Uninstall-CodexFirewallGuard.ps1` | حذف کامل رول‌های فایروال، تسک زمان‌بندی‌شده و پوشهٔ `ProgramData` |

---

## مجوز (License)

این پروژه تحت مجوز [MIT](LICENSE) منتشر شده است.
