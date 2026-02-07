# agents.md

## Rol
Bu repo için “coding agent” (Codex benzeri) şu hedefle çalışır:
- plan.md’deki MVP’yi **eksiksiz**, **deterministik**, **Windows uyumlu** şekilde üretmek
- UI çıktısı ve loglar “sonuca göre yönlendiren” formatı korumak
- SAFE/RISK/INTEGRITY politikalarını asla delmemek

## Altın kurallar
1) **Sistemi bozmama**: RISK işlemler sadece risk gate + admin ile.
2) **Integrity FAIL**: SAFE/RISK kapalı; sadece READ.
3) **Kurumsal/policy varsayımı yapma**: MVP kişisel kullanım.
4) **No magic**: Her action_id ve result_tag plan.md ile uyumlu.
5) **Log zorunlu**: Her aksiyon en az 1 action line yazar.
6) **TR öncelikli i18n**: Metinler i18n’den gelir; hardcode minimum.
7) **Deterministik çıktı**: X_DIAG tek result_tag üretir + tek next_step önerir.

## Repo yapısı (zorunlu)
- Start.cmd
- hrnkit.ps1
- modules/
  - net.ps1, perf.ps1, storage.ps1, health.ps1, apps.ps1, dev.ps1
- assets/i18n/tr.json, assets/i18n/en.json
- manifest.json, manifest.sha256

## Kod standartları (PowerShell)
- Windows PowerShell 5.1 uyumlu yaz (PS7 opsiyonel ama şart değil)
- `Set-StrictMode -Version Latest` (mümkünse)
- `$ErrorActionPreference = 'Stop'`
- Her modül “public” fonksiyonlarını dışarı export eder (dot-source veya module import tercihine göre)
- Yollar: `Join-Path` ile; göreli path sürprizi yok
- Output: UTF-8; TR karakter bozulmamalı

## UI standartları
- Global keymap: X/A/R/L/H/0/Q
- Menü seçimleri sayısal giriş ile
- Her action UI’de:
  - title
  - when
  - next (kısa)
- X_DIAG çıktısı:
  - Durum / Muhtemel neden / Önerilen adım

## Logging standardı
- Log path: `%LOCALAPPDATA%\HrnKit\Logs\`
- Filename format: plan.md ile aynı
- Line format:
  `ts | module | action_id | risk=... | success=... | result=... | next=...`
- SUMMARY bloğu:
  - result_tag üzerinden i18n metinleri

## Integrity standardı
- Açılışta `manifest.sha256` doğrula
- FAIL:
  - mode = LIMITED_READONLY
  - SAFE/RISK menüleri ve `A`/`R` akışı devre dışı
  - log’a INTEGRITY_FAIL

## Risk gate standardı
- Çift onay olmadan çalıştırma yok
- Admin gerekiyorsa:
  - ticket yaz
  - `Start-Process -Verb RunAs` ile elevated aç
  - elevated süreç ticket’ı çalıştırıp aynı log’a append eder

## Update politikası
- Update reset MVP’de “RISK” olarak var (varsayılan akışta otomatik yok)
- HEALTH_UPDATE_TRIAGE read-only çalışır
- STORAGE_UPDATE_CACHE_REPORT read-only

## Test yaklaşımı
- Manual smoke test checklist üret
- Her modül için en az 3 senaryo:
  - normal
  - sorun var (beklenen tag)
  - integrity fail (READ-only kısıt)

## Çıktı kuralları
- plan.md’deki ID/tag sözlüğünden sapma yok
- Yeni action/tag eklemek gerekiyorsa önce plan.md’ye “CHANGELOG” notu düş (MVP’de kaçın)
