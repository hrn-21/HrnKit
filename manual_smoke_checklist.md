# HrnKit Manual Smoke Checklist (MVP)

## Ortak Ön Koşullar
- `Start.cmd` ile uygulamayı aç.
- Log klasörü: `%LOCALAPPDATA%\HrnKit\Logs\`
- Her aksiyon sonrası logda action line formatını doğrula:
`ts | module | action_id | risk=... | success=... | result=... | next=...`

## Zorunlu Senaryolar

### 1) Integrity FAIL -> READ-only
- Hazırlık: `set HRNKIT_SIMULATE_INTEGRITY_FAIL=1`
- Beklenen:
- Açılışta `LIMITED_READONLY` mesajı görünür.
- SAFE/RISK aksiyonlar çalışmaz.
- READ aksiyonları çalışır.
- Logda `INTEGRITY_FAIL` satırı vardır.

### 2) NET_PING_PACK
- Adım: NET menüsünde `NET_PING_PACK` çalıştır.
- Beklenen:
- Gateway / `1.1.1.1` / Domain test satırı görünür.
- Tek result tag üretilir.
- Logda `module=NET action_id=NET_PING_PACK risk=READ` satırı vardır.

### 3) NET_X_DIAG
- Adım: NET menüsünde `NET_X_DIAG` veya `X` tuşu.
- Beklenen:
- Ekranda `Durum / Muhtemel neden / Önerilen adım` görünür.
- Tek result tag ve tek önerilen adım vardır.
- Log summary bloğu yazılır.

### 4) RISK + Admin Ticket (NET_STACK_RESET)
- Adım: NET menüsünde `NET_STACK_RESET`.
- Beklenen:
- Çift onay ekranı çıkar.
- Admin değilse ticket `%LOCALAPPDATA%\\HrnKit\\Tickets\\` altında oluşur.
- `RunAs` ile elevated süreç çağrılır.
- Elevated süreç aynı log dosyasına append eder.

## Modül Bazlı 3 Senaryo

### NET
- Normal: `NET_PING_PACK` başarılı.
- Sorunlu: DNS kapalı iken `NET_X_DIAG` -> `NET_DNS_FAIL`.
- Integrity fail: `NET_PROXY_SET_DIRECT` veya `NET_STACK_RESET` bloklanır.

### PERF
- Normal: `PERF_X_DIAG` çalışır ve fallback tag döner.
- Sorunlu: `PERF_RESTART_EXPLORER` SAFE onay iptal edilirse `success=false`.
- Integrity fail: SAFE aksiyonlar bloklanır, READ aksiyonlar çalışır.

### STORAGE
- Normal: `STORAGE_X_DIAG` fallback tag döner.
- Sorunlu: `STORAGE_TEMP_CLEAN` SAFE onay iptalinde işlem iptal edilir.
- Integrity fail: SAFE blok, READ çalışır.

### HEALTH
- Normal: `HEALTH_X_DIAG` fallback tag döner.
- Sorunlu: `HEALTH_UPDATE_RESET_COMPONENTS` RISK akışı stub mesajı verir.
- Integrity fail: SAFE/RISK blok, READ çalışır.

### APPS
- Normal: `APPS_X_DIAG` fallback tag döner.
- Sorunlu: `APPS_WSRESET` SAFE onay iptal edilirse iptal edilir.
- Integrity fail: SAFE blok, READ çalışır.

### DEV
- Normal: `DEV_X_DIAG` fallback tag döner.
- Sorunlu: `DEV_AUDIO_SERVICES_REFRESH` SAFE onay iptal edilirse iptal edilir.
- Integrity fail: SAFE blok, READ çalışır.

## Log & Rapor
- `LOG_OPEN_FOLDER`: klasör açılır, log satırı yazılır.
- `LOG_LAST_SUMMARY`: son SUMMARY satırları görüntülenir.
- `LOG_EXPORT_LAST`:
- `--usbRoot` yoksa net hata mesajı.
- USB write-protect durumda erişim hatası mesajı.
