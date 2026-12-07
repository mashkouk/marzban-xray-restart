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

نصب‌کننده می‌پرسد:

```
Restart every how many hours? (1, 2, 3, 4, 6, 8, 12, 24): 6
```

بدون پرسش:

```bash
sudo bash install.sh --hours 6 --yes
```

اجرا در دقیقهٔ مشخص (پیش‌فرض دقیقهٔ ۰ است):

```bash
sudo bash install.sh --hours 6 --minute 15 --yes
```

دیدن کرونِ تولیدشده بدون نصب:

```bash
bash install.sh --hours 6 --print-cron
```

## زمان‌بندی

کرون کاملاً ساعتی و در دقیقهٔ صفر هر ساعت است:

| هر چند ساعت | کرون |
|---|---|
| `1` | `0 * * * *` |
| `2` | `0 */2 * * *` |
| `3` | `0 */3 * * *` |
| `4` | `0 */4 * * *` |
| `6` | `0 */6 * * *` |
| `8` | `0 */8 * * *` |
| `12` | `0 */12 * * *` |
| `24` | `0 0 * * *` |

فقط این مقادیر دقیق‌اند، چون باید ۲۴ بر تعداد ساعت بخش‌پذیر باشد. عددی مثل `5` پذیرفته نمی‌شود و نصب‌کننده گزینه‌های مجاز را نشان می‌دهد.

زمان‌بندی بر اساس ساعت سرور است (در این سرور UTC). برای اجرا در ساعت مشخص، بعد از نصب می‌توانی دقیقه/ساعت خط کرون را دستی تغییر بدهی؛ مثلاً به‌جای `0 */6 * * *` بنویس `30 1-23/6 * * *` (۰۱:۳۰، ۰۷:۳۰، … به وقت سرور).

اگر روی سرور بکاپ زمان‌بندی‌شده داری (مثلاً هر ۳۰ دقیقه در دقیقهٔ ۰ و ۳۰)، ری‌استارت را به دقیقهٔ ۱۵ ببر تا هیچ‌وقت هم‌زمان نشوند:

```bash
sudo bash install.sh --hours 3 --minute 15 --yes
```

## فایل‌های نصب‌شده

| مورد | مسیر |
|---|---|
| ری‌استارت دستی | `/usr/local/bin/marzban-xray-restart.sh` |
| حذف | `/usr/local/bin/marzban-xray-restart-uninstall.sh` |
| تنظیمات | `/etc/default/marzban-xray-restart` |
| زمان‌بندی | `/etc/cron.d/marzban-xray-restart` |
| لاگ | `/var/log/marzban-xray-restart.log` |

## دستورها

| می‌خواهم… | دستور |
|---|---|
| همین حالا ری‌استارت کنم (زمان‌بندی دست نمی‌خورد) | `sudo marzban-xray-restart.sh` |
| فقط تست کنم پنل و توکن درست‌اند (ری‌استارت نمی‌شود) | `sudo marzban-xray-restart.sh --check` |
| زمان‌بندی فعلی را ببینم | `cat /etc/cron.d/marzban-xray-restart` |
| لاگ ری‌استارت‌ها را ببینم | `tail -n 20 /var/log/marzban-xray-restart.log` |
| بازه را عوض کنم | بخش «تغییر بازه» پایین |
| کامل حذف کنم | `sudo marzban-xray-restart-uninstall.sh` |

### تغییر بازه

نصب‌کننده را دوباره اجرا کن؛ خودش بازهٔ جدید را می‌پرسد و همان فایل کرون را بازنویسی می‌کند:

```bash
curl -fsSL https://raw.githubusercontent.com/mashkouk/marzban-xray-restart/main/install.sh | sudo bash
```

اگر مخزن را روی سرور داری:

```bash
cd /path/to/marzban-xray-restart
sudo bash install.sh
```

بدون پرسش، مثلاً هر ۶ ساعت:

```bash
curl -fsSL https://raw.githubusercontent.com/mashkouk/marzban-xray-restart/main/install.sh | sudo bash -s -- --hours 6 --yes
```

لازم نیست کرون قدیمی را دستی پاک کنی؛ نصب دوباره آن را جایگزین می‌کند.

### حذف

```bash
sudo marzban-xray-restart-uninstall.sh          # کرون و فایل‌ها حذف می‌شوند، لاگ می‌ماند
sudo marzban-xray-restart-uninstall.sh --purge  # لاگ هم پاک می‌شود
```

این دستور بعد از نصب یک‌خطی هم در دسترس است، چون نصب‌کننده خودش آن را در `/usr/local/bin` می‌گذارد.

## تشخیص خودکار

| مورد | روش |
|---|---|
| نام کانتینر | برچسب `com.docker.compose.service=marzban`، سپس `marzban-marzban-1` |
| آدرس API | `UVICORN_PORT` و وجود `UVICORN_SSL_CERTFILE` از `/opt/marzban/.env` |
| ادمین sudo | اولین ادمین sudo در دیتابیس پنل (یا `MARZBAN_SUDO_USER`) |

اگر مسیر `.env` یا نام کانتینر فرق دارد:

```bash
sudo MARZBAN_ENV_FILE=/path/.env bash install.sh --container my-marzban --api-url https://127.0.0.1:8443
```

## نکته‌ها

- ری‌استارت Xray اتصال‌های فعال را حدود ۱ تا ۲ ثانیه قطع می‌کند؛ بازهٔ خیلی کوتاه توصیه نمی‌شود.
- فقط مرزبان داکری پشتیبانی می‌شود (توکن داخل کانتینر ساخته می‌شود).
- اگر پنل روی HTTPS با گواهی معتبر بالا نیامده باشد، `curl -k` استفاده می‌شود.
