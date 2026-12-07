# marzban-xray-restart

ری‌استارت زمان‌بندی‌شدهٔ هستهٔ Xray در مرزبان، دقیقاً با همان کاری که دکمهٔ «♻️ ری‌استارت Xray» در ربات تلگرام انجام می‌دهد.

## چرا API و نه ری‌استارت مستقیم؟

دکمهٔ ربات داخل همان پروسهٔ زندهٔ پنل این کارها را می‌کند:

```python
config = xray.config.include_db_users()   # کانفیگ تازه از دیتابیس
xray.core.restart(config)                 # stop + start پروسهٔ xray
# و ری‌استارت نودهای متصل
```

اگر همین را در یک پروسهٔ جدا (مثلاً `docker exec python`) اجرا کنی، آن پروسه یک **Xray دوم** بالا می‌آورد و با Xray اصلی سر پورت‌ها تداخل می‌کند. بنابراین این ابزار یک توکن sudo کوتاه‌عمر را با کلید خود پنل می‌سازد و `POST /api/core/restart` را صدا می‌زند؛ یعنی همان کد، داخل همان پروسه‌ای که مالک Xray است اجرا می‌شود. هیچ پسوردی روی دیسک ذخیره نمی‌شود.

## نصب

یک‌خطی:

```bash
curl -fsSL https://raw.githubusercontent.com/mashkouk/marzban-xray-restart/main/install.sh | sudo bash
```

یا از داخل مخزن:

```bash
sudo bash install.sh
```

نصب‌کننده بازه را می‌پرسد و فرمت‌های `m` (دقیقه)، `h` (ساعت) و `d` (روز) را قبول می‌کند:

```
Restart interval (e.g. 40m or 3h): 3h
```

بدون پرسش:

```bash
sudo bash install.sh --interval 40m --yes
```

حداقل `5m` و حداکثر `7d` مجاز است.

## زمان‌بندی

یک خط cron در `/etc/cron.d/marzban-xray-restart` هر دقیقه اجرا می‌شود و خود اسکریپت تصمیم می‌گیرد که بازه رسیده یا نه. به همین دلیل بازه‌هایی مثل `40m` که در cron معمولی قابل بیان نیستند هم دقیق کار می‌کنند.

- وضعیت آخرین اجرا: `/var/lib/marzban-xray-restart/last-run`
- لاگ: `/var/log/marzban-xray-restart.log` (خودکار تا ۱ مگابایت کوتاه می‌شود)
- قفل هم‌زمانی: `/var/lock/marzban-xray-restart.lock`

پس از نصب، اولین ری‌استارت بعد از گذشت بازه انجام می‌شود؛ نصب‌کننده خودش ری‌استارت نمی‌کند.

## دستورها

```bash
# اجرای فوری، مستقل از زمان‌بندی
sudo marzban-xray-restart.sh

# فقط تست اتصال و توکن، بدون ری‌استارت
sudo marzban-xray-restart.sh --check

# شبیه‌سازی تصمیم زمان‌بند
sudo marzban-xray-restart.sh --dry-run

# حذف کامل
sudo bash uninstall.sh          # لاگ می‌ماند
sudo bash uninstall.sh --purge  # لاگ هم پاک می‌شود
```

تغییر بازه: فایل `/etc/default/marzban-xray-restart` را ویرایش کن یا نصب‌کننده را دوباره اجرا کن.

## تشخیص خودکار

نصب‌کننده این‌ها را خودش پیدا می‌کند:

| مورد | روش |
|---|---|
| نام کانتینر | برچسب `com.docker.compose.service=marzban`، سپس `marzban-marzban-1` |
| آدرس API | `UVICORN_PORT` و وجود `UVICORN_SSL_CERTFILE` از `/opt/marzban/.env` |
| ادمین sudo | اولین ادمین sudo در دیتابیس پنل (یا `MARZBAN_SUDO_USER`) |

اگر مسیر `.env` یا نام کانتینر فرق دارد، با `--container` و `--api-url` یا متغیرهای محیطی بده:

```bash
sudo MARZBAN_ENV_FILE=/path/.env bash install.sh --container my-marzban --api-url https://127.0.0.1:8443
```

## نکته‌ها

- ری‌استارت Xray اتصال‌های فعال را حدود ۱ تا ۲ ثانیه قطع می‌کند؛ بازه‌های خیلی کوتاه توصیه نمی‌شود.
- این ابزار فقط برای مرزبانِ داکری است (چون توکن را داخل کانتینر می‌سازد).
- اگر پنل روی HTTPS با گواهی معتبر بالا نیامده باشد، `curl -k` استفاده می‌شود.
