# plan.md

## 0) Proje adı
**HrnKit**

## 1) Amaç
IT/BT çalışanlarının sahada/evde sık karşılaştığı Windows sorunlarını **USB’den çalıştırılan** bir konsol araç ile:
- hızlıca **tespit etmek** (READ),
- PC kaynaklıysa **güvenli düzeltmeleri uygulamak** (SAFE),
- PC kaynaklı değilse (kablo/port/modem/ISP vb.) **net biçimde ayırıp yönlendirmek**,
- tüm aksiyonları **loglamak** ve gerekirse **export** edebilmek.

## 2) Kapsam (MVP)
### 2.1 Desteklenen platform
- Windows 10/11
- PowerShell (tercih: Windows PowerShell 5.1; garantili)

### 2.2 Çalıştırma modeli
- USB içinde `Start.cmd` ile **kullanıcı manuel başlatır** (autorun yok).
- USB write-protect olabilir: bu yüzden **loglar PC’ye** yazılır.

### 2.3 MVP modülleri (ana başlıklar)
1) Ağ & İnternet  
2) Performans & Donma  
3) Depolama & Temizlik  
4) Sistem Sağlığı  
5) Uygulamalar  
6) Aygıtlar  
7) Log & Rapor (yardımcı)

### 2.4 Altın kurallar
- **Sistemi bozmama**: riskli aksiyonlar ayrı kapıda, çift onay + genellikle admin.
- Kurumsal/policy senaryoları hedef değil.
- Integrity (bütünlük) FAIL durumunda: sadece READ mod.

## 3) Kapsam dışı (MVP dışı)
- Otomatik driver kaldırma/kurma
- DriverStore paket silme
- Registry “temizleme”
- Yazıcı özel modülü (ileride Aygıtlar altında düşünülebilir)
- Kurumsal domain/policy entegrasyonları

## 4) Kullanıcı deneyimi (UI)
### 4.1 Global tuş standardı
- `1-9`: seçenek
- `X`: modül otomatik teşhis (X_DIAG)
- `A`: önerilen SAFE düzeltmeyi uygula (varsa)
- `R`: riskli işlemler menüsü / risk kapısı (varsa)
- `L`: log klasörünü aç / son log özeti
- `H`: yardım
- `0`: geri
- `Q`: çıkış

### 4.2 Ekran standardı
- Üst bar: `HrnKit vX.Y | MODÜL | PC | USER | TS`
- Orta: menü
- Alt: kısayollar

### 4.3 “Ne zaman / Sonuç → Sonraki adım” standardı
Her aksiyon UI’de 2-3 kısa satırla:
- **Ne zaman?**
- **Sonuç → Sonraki adım**

X teşhis çıktısı ayrıca 3 satır üretir:
- **Durum**
- **Muhtemel neden**
- **Önerilen adım**

## 5) SAFE / RISK politikası
### 5.1 Sınıflar
- READ: değişiklik yok
- SAFE: düşük yan etki, uygulanabilir düzeltme (bazıları onaylı)
- RISK: reset/planlama/sistem bileşeni müdahalesi; çift onay + admin

### 5.2 RISK kapısı (çift onay)
- Aşama 1: bilgilendirme
- Aşama 2: iki onay
- Admin gerekiyorsa: UAC ile yeniden çalıştırma önerisi

## 6) Admin’e yükseltme (ticket/resume)
- Admin gerektiren aksiyon seçilirse:
  1) `%LOCALAPPDATA%\HrnKit\Tickets\` altına ticket JSON yazılır
  2) PowerShell `-Verb RunAs` ile `--ticket <path>` parametresiyle elevated mod açılır
  3) Elevated süreç aksiyonu çalıştırır, **aynı log’a** yazar, çıkar

## 7) Loglama
### 7.1 Log yolu (kilitli karar)
- `%LOCALAPPDATA%\HrnKit\Logs\`

### 7.2 Dosya adı
- `YYYYMMDD_HHMMSS_mmm_PC_USER.log`

### 7.3 Log formatı
- HEADER (env bilgisi)
- ACTION LINES:
  `ts | module | action_id | risk=READ/SAFE/RISK | success | result_tag | next_step`
- SUMMARY:
  `Durum / Muhtemel neden / Önerilen adım`

## 8) Export (Log & Rapor)
- USB yazılabilir ise: `X:\HrnKit\Exports\` altına kopyalama
- USB write-protect ise: net hata mesajı (export yapılamaz)
- Opsiyonel: “redaction mode” (IP/domain maskeleme) export sırasında

## 9) Integrity (manifest + sha256)
### 9.1 Dosya yapısı
- `Start.cmd`
- `hrnkit.ps1`
- `modules\*.ps1`
- `assets\i18n\tr.json`, `assets\i18n\en.json`
- `manifest.json`
- `manifest.sha256`

### 9.2 Dahil edilen dosyalar
- İşlevi etkileyen her şey (script + i18n + start + manifest)

### 9.3 FAIL davranışı
- “LIMITED_READONLY” mod:
  - READ çalışır
  - SAFE/RISK devre dışı
  - Log’a `INTEGRITY_FAIL` yaz

## 10) i18n (TR öncelikli)
- `assets/i18n/tr.json` ve `en.json`
- Anahtar standardı:
  - `module.<mod>.title`
  - `action.<ACTION_ID>.title|when|next`
  - `result.<RESULT_TAG>.status|cause|next`
  - `risk.*`, `admin.*`, `integrity.*`, `export.*`

## 11) MVP Action ID kataloğu (özet)
### NET
- NET_X_DIAG, NET_PING_PACK, NET_IPCONFIG_ALL, NET_RENEW_IP, NET_FLUSH_DNS, NET_NSLOOKUP, NET_TRACERT, NET_PROXY_CHECK, NET_PROXY_SET_DIRECT (SAFE/onaylı), NET_STACK_RESET (RISK)
### PERF
- PERF_X_DIAG, PERF_FAST_SUMMARY, PERF_CPU_TOP, PERF_RAM_PRESSURE, PERF_DISK_PRESSURE, PERF_STARTUP_SHORTCUT, PERF_EVENT_ERRORS_SHORTCUT, PERF_RESTART_EXPLORER (SAFE/onaylı), PERF_UPTIME_INFO
### STORAGE
- STORAGE_X_DIAG, STORAGE_DISK_SUMMARY, STORAGE_TEMP_CLEAN, STORAGE_RECYCLE_SHORTCUT, STORAGE_BIG_FOLDERS_REPORT, STORAGE_DOWNLOADS_TOP, STORAGE_WINDOWS_CLEAN_SHORTCUT, STORAGE_UPDATE_CACHE_REPORT, STORAGE_DRIVER_CACHE_REPORT, STORAGE_WINDOWSOLD_REPORT
### HEALTH
- HEALTH_X_DIAG, HEALTH_SYSINFO, HEALTH_EVENT_ERRORS_SUMMARY, HEALTH_SFC_SCAN (SAFE/onaylı), HEALTH_DISM_RESTORE (SAFE/onaylı), HEALTH_DISK_CHECK_REPORT, HEALTH_SERVICES_REPORT, HEALTH_UPDATE_TRIAGE (READ), HEALTH_UPDATE_SETTINGS_SHORTCUT (READ), HEALTH_UPDATE_RESET_COMPONENTS (RISK), HEALTH_CHKDSK_SCHEDULE (RISK)
### APPS
- APPS_X_DIAG, APPS_APP_STATUS_SUMMARY, APPS_APPS_FEATURES_SHORTCUT, APPS_CRASH_SUMMARY_SHORTCUT, APPS_BROWSER_TRIAGE, APPS_WSRESET (SAFE/onaylı), APPS_CACHE_LOCATIONS_SHORTCUT, APPS_INSTALLER_TRIAGE, APPS_WINDOWS_SECURITY_SHORTCUT
### DEV
- DEV_X_DIAG, DEV_DEVICE_STATUS_SUMMARY, DEV_AUDIO_OUTPUT_SHORTCUT, DEV_MIC_INPUT_SHORTCUT, DEV_CAMERA_PRIVACY_SHORTCUT, DEV_MIC_PRIVACY_SHORTCUT, DEV_BLUETOOTH_SHORTCUT, DEV_USB_TRIAGE, DEV_DEVICE_MANAGER_SHORTCUT, DEV_DRIVER_ERRORS_SHORTCUT, DEV_AUDIO_SERVICES_REFRESH (SAFE/onaylı)

## 12) MVP Result Tag sözlüğü (özet)
### NET
- NET_NO_ACTIVE_ADAPTER, NET_DHCP_NO_IP, NET_LOCAL_LINK_FAIL, NET_WAN_OR_ISP_FAIL, NET_DNS_FAIL, NET_PROXY_SUSPECT, NET_CAPTIVE_PORTAL_SUSPECT, NET_OK_BUT_WEB_FAIL
### PERF
- PERF_LOW_DISK_SPACE, PERF_CPU_PRESSURE, PERF_MEMORY_PRESSURE, PERF_DISK_PRESSURE, PERF_SHELL_HANG_SUSPECT, PERF_NORMAL_RESOURCES_BUT_HANGS
### STORAGE
- STORAGE_LOW_SPACE, STORAGE_DOWNLOADS_BLOAT, STORAGE_APPDATA_CACHE_SUSPECT, STORAGE_UPDATE_CACHE_SUSPECT, STORAGE_DRIVER_INSTALLER_CACHE_SUSPECT, STORAGE_WINDOWSOLD_PRESENT, STORAGE_NO_CLEAR_BLOAT
### HEALTH
- HEALTH_SYSTEM_FILES_SUSPECT, HEALTH_SYSTEM_FILES_FIXED, HEALTH_SYSTEM_FILES_UNFIXED, HEALTH_DISK_ERRORS_SUSPECT, HEALTH_DRIVER_ERRORS_SUSPECT, HEALTH_UPDATE_COMPONENT_SUSPECT, HEALTH_NO_CLEAR_SYSTEM_FAULT
### APPS
- APPS_LOW_DISK_SPACE, APPS_REPEATED_APP_CRASH, APPS_STORE_COMPONENT_SUSPECT, APPS_NETWORK_DEPENDENCY_SUSPECT, APPS_NO_CLEAR_APP_ROOT_CAUSE
### DEV
- DEV_WRONG_DEFAULT_AUDIO, DEV_MIC_PRIVACY_BLOCK, DEV_CAM_PRIVACY_BLOCK, DEV_BLUETOOTH_OFF_OR_MISSING, DEV_USB_DEVICE_ENUM_FAIL, DEV_DRIVER_ERROR_TRACE, DEV_NO_CLEAR_DEVICE_ROOT_CAUSE

## 13) Milestones (MVP sırası)
1) Repo iskeleti + Start.cmd + hrnkit.ps1 CLI
2) Manifest + sha256 doğrulama + LIMITED_READONLY
3) Logging altyapısı + Log & Rapor menüsü
4) i18n altyapısı (TR) + birkaç kritik result/action metni
5) Modül altyapısı (NET/PERF/STORAGE/HEALTH/APPS/DEV) — stub + menüler
6) NET modülü tam (Ping Pack + X_DIAG + DNS/proxy)
7) PERF + STORAGE temel
8) HEALTH (SFC/DISM + update triage + risk gate)
9) APPS + DEV temel
10) Manual test checklist + kabul kriterleri

## 14) Kabul kriterleri (MVP)
- Start.cmd ile USB’den açılır
- Integrity PASS/FAIL doğru çalışır (FAIL = READ only)
- Log dosyası doğru konuma, doğru formatta yazılır
- NET Ping Pack ve NET X_DIAG doğru ayrıştırır (gateway/ip/dns/proxy)
- SAFE aksiyonlar onay mekanizmasına uyar
- RISK aksiyonlar çift onay + admin gating ile çalışır
- TR dilinde menü + sonuç metinleri görünür, EN dosyası iskelet hazır
