"""
SınıfCepte - Kaynakları birleştirip boru hattına verilecek ham veriyi üretir.

    python scripts/maarif/merge_sources.py

İKİ resmî kaynak vardır ve hiçbiri diğerini kapsamaz:

  1. TYMM taslak yıllık planları -> fetch/import_tymm_plans.py
     tymm.meb.gov.tr/taslak-cerceve-planlari
     MEB Eylül 2026'da ilkokul ve ortaokulu da yayımladı; artık
     yalnızca lise değil, 1-12 arası kapsanıyor.

  2. DÖGM çerçeve yıllık planları -> fetch_dogm_plans.py
     dogm.meb.gov.tr - İmam Hatip ve din dersleri. Bu dersler TYMM
     portalında YOKTUR; panelin İHÖ sekmesini yalnızca bu kaynak doldurur.

## Zümre Excel'i neden kaynak DEĞİL

Önceden 1-8. sınıf için mevcut yayın verisi taban alınıyordu; o veri
okulun kendi Excel yıllık planından üretilmişti ve bir önceki yıla
aitti. MEB artık bu kademeler için resmî plan yayımladığından elle
girilen veriye gerek kalmadı — ve eski veriyi resmî kaynakla
karıştırmak, öğretmene güncel olmayan içerik göstermek demekti.

MEB'in yıllık plan yayımlamadığı seçmeli dersler (Bilim Uygulamaları,
Görgü Kuralları, Yazarlık, Trafik Güvenliği...) ders listesinde kalır
ama haftalık içerikleri UYDURULMAZ; panelde "resmî planı yok" diye
ayrı gösterilir.

Aynı (sınıf, ders, yayınevi, hafta) için birden fazla kayıt gelirse
öncelik: DÖGM > TYMM.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import sys

if hasattr(sys.stdout, "reconfigure"):
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")

REPO_ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
SOURCES_DIR = os.path.join(REPO_ROOT, "data_sources")
SHIPPED = os.path.join(REPO_ROOT, "assets", "data", "official_maarif_kazanimlar.json")
DEFAULT_OUTPUT = os.path.join(SOURCES_DIR, "merged_raw.json")

RAW_FIELDS = (
    "gradeLevel", "subjectName", "publisher", "weekNumber",
    "unitTitle", "topicTitle", "outcomeDescription", "outcomeCode",
    "maarifSummary", "maarifValues", "maarifSkills", "differentiation",
    "category", "isEstimatedSchedule",
    # Kaynak bilgisi PAKETE kadar tasinmali: Maarif rozeti buradan
    # turetiliyor. Tasinmayinca rozet metin aramasina dusuyor ve
    # yanlis basiliyordu (olcum: 89 ders rozet almasi gerekirken
    # almiyordu).
    "sourcePortal", "sourceProgram",
    # 7 Kasım 2026 içe aktarıcısı: yapılandırılmış kazanımlar ve MEB
    # planının kendi sütunları. Taşınmazsa build_curriculum metni yeniden
    # koddan böler ve adım-kazanım bağı yine kaybolur.
    "outcomeParts", "isOtpWeek", "hasOtpNote", "isContinuation",
    "lessonHours", "assessment", "specialDays", "sourceFile", "sourceSheet",
    "calendarNotes",
)


def to_raw(record: dict) -> dict:
    return {key: record.get(key) for key in RAW_FIELDS}


def load(path: str, label: str) -> list[dict]:
    if not os.path.exists(path):
        print(f"  {label:<34} (yok, atlandi)")
        return []
    with open(path, "r", encoding="utf-8") as handle:
        data = json.load(handle)
    print(f"  {label:<34} {len(data)} kayit")
    return data


def main() -> int:
    parser = argparse.ArgumentParser(description="Kaynak birleştirici")
    parser.add_argument("--output", default=DEFAULT_OUTPUT)
    parser.add_argument("--tymm", nargs="+",
                        default=[os.path.join(SOURCES_DIR, "tymm_plan_raw.json")])
    parser.add_argument("--dogm", default=os.path.join(SOURCES_DIR, "dogm_plan_raw.json"))
    parser.add_argument("--elective", default=os.path.join(SOURCES_DIR, "elective_plan_raw.json"))
    # ESKİ PAKETTEN TAŞIMA KAPALI (7 Kasım 2026).
    #
    # Resmî planı olmayan dersler yayındaki pakette duruyorsa oradan geri
    # alınıyordu. Paket bu betiğin kendi çıktısı olduğu için kaynağı
    # belirsiz içerik ("ALMANCA / TYMM (Maarif Modeli)", 1-2. sınıfta
    # "Beden Eğitimi ve Spor") her üretimde kendini yeniden üretiyordu.
    # İçerik uydurulmaz: MEB planı yoksa ders yalnızca program PDF'inden
    # üretilen seçmeli kaydıyla (tahminî dağılım) gelir.
    parser.add_argument("--eski-paket", action="store_true",
                        help="Yayındaki paketten resmî planı olmayan dersleri taşı (önerilmez)")
    args = parser.parse_args()

    print("Kaynaklar okunuyor:")
    shipped = load(SHIPPED, "mevcut yayin verisi") if args.eski_paket else []
    tymm = [r for yol in args.tymm for r in load(yol, f"TYMM {os.path.basename(yol)}")]
    dogm = load(args.dogm, "DOGM cerceve planlari (IHO)")
    elective = load(args.elective, "Secmeli ders planlari (tahmini)")

    if not shipped and not tymm and not dogm and not elective:
        print("\nHATA: Hicbir kaynak bulunamadi.")
        return 1

    # Anahtar: aynı dersin aynı haftası tek kayıt olmalı.
    merged: dict[tuple, dict] = {}

    def add(records: list[dict], overwrite: bool) -> int:
        added = 0
        for record in records:
            # publisher ANAHTAR ICIN normallestirilir.
            #
            # "MEB Yayinlari" ve bos ayni seyi ifade ediyor: "okul
            # turu belirtilmemis". Ayri sayilinca ayni hafta iki kez
            # giriyordu — olcumde Bilim Uygulamalari 5. sinifta hafta
            # 1 DORT KEZ vardi (iki kaynak x iki publisher yazimi).
            #
            # Gercek okul turleri (Anadolu / Fen / Sosyal Bilimler
            # Lisesi) ayri kalmaya devam eder: ayni sinifin farkli
            # planlarini tasiyorlar.
            pub = (record.get("publisher") or "").casefold().strip()
            if pub in ("", "meb yayınları", "meb yayinlari"):
                pub = ""
            key = (
                record.get("gradeLevel"),
                (record.get("subjectName") or "").casefold(),
                pub,
                record.get("weekNumber"),
            )
            if key in merged and not overwrite:
                continue
            merged[key] = to_raw(record)
            added += 1
        return added

    # RESMİ KAYNAKLAR TABANDIR.
    #
    # Önce 1-8 için mevcut yayın verisi taban alınıyordu; o veri okulun
    # kendi Excel planından geliyordu ve bir önceki yıla aitti. MEB
    # artık bu kademeleri de yayımladığı için gerek kalmadı.
    print(f"\nTYMM eklenen        : {add(tymm, overwrite=True)}")
    print(f"DOGM eklenen        : {add(dogm, overwrite=True)}")

    # MEB'in resmî planı OLMAYAN dersler yalnızca ders listesinde
    # kalsın diye mevcut veriden alınır; içerikleri uydurulmaz.
    #
    # Kapsam DERS+KADEME bazında bakılır. Ders adına bakmak yetmiyordu:
    # ölçümde Teknoloji ve Tasarım 7. sınıfta 33 hafta HEM resmî HEM
    # eski kayıtla görünüyordu. Sebep, birleştirme anahtarının
    # publisher içermesi — eski kayıtta "MEB Yayınları", resmîde boş,
    # ikisi ayrı sayılıyordu. Öğretmen aynı haftayı iki kez görüyordu.
    resmi_kapsam = {
        (r.get("gradeLevel"), (r.get("subjectName") or "").casefold())
        for r in list(tymm) + list(dogm)
    }
    # Aynı branşın farklı yazımları da kapsama girmeli: eski veride
    # "BEDEN EGITIMI VE SPOR", resmîde "Beden Eğitimi ve Spor".
    def _kok(ad: str) -> str:
        return "".join(ch for ch in (ad or "").casefold() if ch.isalnum())

    resmi_kok = {
        (r.get("gradeLevel"), _kok(r.get("subjectName")))
        for r in list(tymm) + list(dogm)
    }
    # İÇERİK de kontrol edilir, yalnızca ders ADI değil.
    #
    # Ad süzgeci tek başına GERİ BESLEME DÖNGÜSÜ üretiyordu: MEB
    # `insan-haklarivatandaslik-ve-demokrasi-dersi.zip` içinde Beden
    # Eğitimi ve Oyun planını yayımlamış. Dosya gerçek içeriğine
    # eşlenince resmî kaynakta artık "İnsan Hakları" ADI yok; süzgeç
    # bu dersi "resmî planı olmayan" sanıp ESKİ PAKETTEN geri taşıdı.
    # Kendi çıktımız girdiye dönüştüğü için sahte ders üç yeniden
    # üretimde de silinmedi (ölçüm: 156 kayıt, kazanımları BEO.*).
    #
    # Artık kazanım kodu önekine de bakılır: aynı önek resmî kaynakta
    # varsa o içerik zaten doğru derste duruyor demektir, taşınmaz.
    def _onek(record: dict) -> str:
        text = (record.get("outcomeDescription") or "").strip()
        match = re.match(r"^([A-ZÇĞİÖŞÜ]{2,6})[.\d]", text)
        return match.group(1) if match else ""

    resmi_onek = {
        (r.get("gradeLevel"), _onek(r))
        for r in list(tymm) + list(dogm)
        if _onek(r)
    }
    # TATİL/OTP KARTI TEK BAŞINA DERS YARATMAZ.
    #
    # Önek süzgeci bir dersi elediğinde o dersin tatil ve OTP kayıtları
    # geride kalıyordu: kazanım kodu taşımadıkları için süzgeçten
    # geçiyorlar, `build_curriculum` onları grup sayıp
    # `_fill_missing_weeks` ile 39 haftaya tamamlıyordu. Sonuç: içi
    # "Zümre öğretmenler kurulu kararları doğrultusunda…" dolgu metniyle
    # dolu SAHTE bir ders (ölçüm: İnsan Hakları 156 kayıt, %83'ü
    # placeholder). Öğretmen listede görüyor ama planın içi boş.
    #
    # ÖLÇÜT KOD DEĞİL, PLACEHOLDER ORANIDIR.
    #
    # "Kazanım kodu taşımayan grubu atla" demek 1. sınıf Türkçe, Kur'an,
    # Görsel Sanatlar gibi GERÇEK dersleri de silerdi: MEB'in eski
    # biçimindeki kodları (`T.D.1.2`, `G.3.1.1`, `Mü.3.A.4`) kaba bir
    # önek taraması görmüyor. Ölçüldü: bu derslerin placeholder oranı
    # 0/39 iken sahte İnsan Hakları dersinde 33/39.
    #
    # Bu yüzden ayırt edici ölçüt placeholder/tatil oranıdır: grubun
    # ders haftalarının yarıdan çoğu dolgu ise o ders gerçek plan
    # taşımıyor demektir ve taşınmaz.
    grup_kayitlari: dict[tuple, list[dict]] = {}
    for record in shipped:
        key = (record.get("gradeLevel"), _kok(record.get("subjectName")))
        grup_kayitlari.setdefault(key, []).append(record)

    gercek_iceriik: dict[tuple, bool] = {}
    for key, items in grup_kayitlari.items():
        dersler = [
            r for r in items
            if not (r.get("isHolidayWeek") or r.get("isOtpWeek")
                    or r.get("isSocialEventWeek"))
        ]
        if not dersler:
            gercek_iceriik[key] = False
            continue
        dolgu = sum(1 for r in dersler if r.get("isPlaceholder"))
        gercek_iceriik[key] = dolgu <= len(dersler) / 2

    plansiz = [
        r for r in shipped
        if (r.get("gradeLevel"),
            (r.get("subjectName") or "").casefold()) not in resmi_kapsam
        and (r.get("gradeLevel"), _kok(r.get("subjectName"))) not in resmi_kok
        and (not _onek(r)
             or (r.get("gradeLevel"), _onek(r)) not in resmi_onek)
        # Grubun tamamı kodsuz (yalnızca tatil/OTP/dolgu) ise taşınmaz.
        and gercek_iceriik.get(
            (r.get("gradeLevel"), _kok(r.get("subjectName"))), False)
    ]
    print(f"Resmi plani olmayan : {add(plansiz, overwrite=False)}")
    # Seçmeli planlar TAHMİNÎ dağılımdır ve resmî planı olan bir
    # ders+kademede HİÇ kullanılmaz.
    #
    # `overwrite=False` tek başına yetmiyordu: birleştirme anahtarı
    # publisher içeriyor ve tahminî kayıtta "MEB Yayınları", resmîde
    # boş. Aynı hafta farklı anahtar üretiyor, çakışmıyor ve yan yana
    # duruyordu — öğretmen aynı haftayı iki kez görüyordu (ölçüm:
    # Teknoloji ve Tasarım 7-8, 33-34 hafta).
    elective_suzulmus = [
        r for r in elective
        if (r.get("gradeLevel"), _kok(r.get("subjectName"))) not in resmi_kok
    ]
    print(f"Secmeli eklenen     : {add(elective_suzulmus, overwrite=False)}")

    records = list(merged.values())
    records.sort(key=lambda r: (r["gradeLevel"], r["subjectName"] or "",
                                r["publisher"] or "", r["weekNumber"] or 0))

    os.makedirs(os.path.dirname(args.output), exist_ok=True)
    with open(args.output, "w", encoding="utf-8") as handle:
        json.dump(records, handle, ensure_ascii=False, indent=2)

    grades = sorted({r["gradeLevel"] for r in records})
    print(f"\nToplam benzersiz    : {len(records)}")
    print(f"Siniflar            : {grades}")
    print(f"\nYazildi: {args.output}")
    print("\nSonraki adim:")
    print(f'  python scripts/maarif/build_curriculum.py --source "{args.output}" --year 2026-2027')
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
