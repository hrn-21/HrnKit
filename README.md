# HrnKit

Windows sorun giderme ve hızlı sistem teşhisi için tasarlanmış, PowerShell 5.1 uyumlu bir terminal aracıdır.

HrnKit, teknik işlemleri tek menü altında toplar ve çıktıyı "sonuca göre yönlendiren" formatta sunar:
- Testler
- Sonuç (OK/WARN/CRIT)
- Gerekirse Teşhis (Durum / Muhtemel neden / Önerilen adım)
- Detay görünümü (`D`)

## Temel Özellikler

- Deterministik teşhis akışı (`X_DIAG` aksiyonları tek `result_tag` üretir)
- TR öncelikli i18n (`assets/i18n/tr.json`, `assets/i18n/en.json`)
- Güvenlik katmanları:
  - `READ`: sadece okuma/rapor
  - `SAFE`: onay gerektiren düşük riskli işlemler
  - `RISK`: çift onay + admin/ticket zorunlu işlemler
- Integrity doğrulaması (`manifest.json` + `manifest.sha256`)
- Ayrıntılı loglama (`%LOCALAPPDATA%\\HrnKit\\Logs\\`)

## Modüller

- `NET` (Ağ ve internet)
- `PERF` (Performans ve donma)
- `STORAGE` (Depolama ve temizlik)
- `HEALTH` (Sistem sağlığı)
- `APPS` (Uygulamalar)
- `DEV` (Aygıtlar)

Her modül menüsünde aksiyonlar kullanıcı diliyle gösterilir:
`<menu> — <purpose>`

## Gereksinimler

- Windows 10/11
- Windows PowerShell 5.1
- Yönetici hakları (yalnızca SAFE/RISK işlemlerinde gerektiğinde)

## Çalıştırma

En kolay yol:

```bat
Start.cmd
```

Doğrudan:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\hrnkit.ps1
```

## CLI Parametreleri

```text
--usbRoot <path>
--lang tr|en
--mode interactive|elevated
--ticket <ticketPath>
```

Örnek:

```powershell
.\hrnkit.ps1 --lang tr --mode interactive
```

## Kısayollar

Global menü akışı:
- `X` Teşhis
- `A` Güvenli aksiyon (uygunsa)
- `R` Riskli aksiyon menüsü (uygunsa)
- `L` Log menüsü
- `H` Yardım
- `0` Geri
- `Q` Çıkış

Sonuç ekranı:
- `D` Detay aç/kapat
- `Enter` Devam
- `0` Geri
- `Q` Çıkış

## Güvenlik ve Integrity Modeli

Uygulama açılışında dosya bütünlüğü doğrulanır:
- `manifest.json` hash kontrolü
- `manifest.sha256` doğrulaması

Integrity `FAIL` durumunda:
- mod `LIMITED_READONLY` olur
- `SAFE` ve `RISK` akışları kapanır
- loga `INTEGRITY_FAIL` yazılır

## Loglama

Log dizini:

```text
%LOCALAPPDATA%\HrnKit\Logs\
```

Aksiyon satırı formatı:

```text
ts | module | action_id | risk=... | success=... | result=... | next=...
```

Ek olarak `SUMMARY` blokları result tag üzerinden yazılır.

## Proje Yapısı

```text
Start.cmd
hrnkit.ps1
modules/
  net.ps1
  perf.ps1
  storage.ps1
  health.ps1
  apps.ps1
  dev.ps1
assets/i18n/
  tr.json
  en.json
manifest.json
manifest.sha256
```

## Not

Bu araç kişisel kullanım odaklı MVP yaklaşımıyla geliştirilmiştir. RISK işlemleri sistemde kalıcı değişiklik yapabilir; işlem öncesi ekrandaki onay ve yönlendirmeler takip edilmelidir.
