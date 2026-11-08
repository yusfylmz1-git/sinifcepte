"""Basılan PDF kapısı: öğretmenin eline geçen günlük/yıllık plan PDF'i paketteki
MEB metnini EKSİKSİZ taşımalı.

    python -I scripts/denetim/pdf_kapisi.py --paket <paket.json> --pdf <klasör> --rapor <rapor.json>

PDF'ler uygulamanın kendi üreticisiyle (geçici test, `dizin.json` ile) üretilir;
bu kapı onları PyMuPDF ile okur ve beklenen içeriği PAKETTEN alır (uygulamanın
kurduğu plan verisinden değil). Karşılaştırma gevşektir (boşluk, satır kayması,
noktalama yok sayılır; harf farkı yakalanır):

  günlük  haftanın her kazanımının kodu, metni, adımları, açıklaması;
          haftanın ölçme, farklılaştırma ve belirli gün/hafta metni
  yıllık  her haftanın kazanım kodu, metni, adımları (bir satıra sığmayıp
          "(devam)" satırına bölünen madde parça parça örtülmeli); belirli
          gün/hafta; ölçmenin başı (hücre kısaltılır, tamamı günlükte)

Kırpılan adım, sayfa sınırında düşen satır, basılamayan harf (yazı tipinde
olmayan glif) böyle görünür.
"""

from __future__ import annotations

import argparse
import collections
import json
import os
import sys

import pymupdf

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from program_pdf import gevsek  # noqa: E402


def pdf_gevsek(yol: str) -> str:
    return gevsek(" ".join(sayfa.get_text() for sayfa in pymupdf.open(yol)))


def en_uzun_onek(g: str, metin: str, on: str = "") -> int:
    """`on + g[:n]` metinde geçen en büyük n (önek varlığı tekdüzedir:
    uzun önek geçiyorsa kısası da geçer, ikili arama yeter)."""
    alt, ust = 0, len(g)
    while alt < ust:
        orta = (alt + ust + 1) // 2
        if on + g[:orta] in metin:
            alt = orta
        else:
            ust = orta - 1
    return alt


def bolunmus_var(g: str, metin: str) -> bool:
    """Yıllık planda bir satıra sığmayan uzun madde kelime sınırından bölünür;
    devamı sonraki satırda "(devam) " önekiyle basılır, arada öteki sütunların
    metni girer. Madde baştan en uzun eşleşen parçaya, kalanı "devam"ın hemen
    ardında aranarak sonuna kadar örtülmeli."""
    i = en_uzun_onek(g, metin)
    parca = 1
    while i < len(g):
        n = en_uzun_onek(g[i:], metin, "devam")
        if n < 10 or parca > 20:
            return False
        i += n
        parca += 1
    return parca > 1


def main() -> int:
    sys.stdout.reconfigure(encoding="utf-8")
    ap = argparse.ArgumentParser()
    ap.add_argument("--paket", required=True)
    ap.add_argument("--pdf", required=True)
    ap.add_argument("--rapor", required=True)
    a = ap.parse_args()

    paket = json.load(open(a.paket, encoding="utf-8"))
    kayit = {(r["gradeLevel"], r["subjectName"], r.get("publisher") or "", int(r["weekNumber"])): r for r in paket}
    dizin = json.load(open(os.path.join(a.pdf, "dizin.json"), encoding="utf-8"))
    sorunlar: list[dict] = []
    sayac = collections.Counter()
    for d in dizin["dizin"]:
        metin = pdf_gevsek(os.path.join(a.pdf, d["dosya"]))
        anahtar = (d["sinif"], d["ders"], d["yayin"])
        haftalar = [d["hafta"]] if d["tur"] == "gunluk" else d["haftalar"]
        for h in haftalar:
            r = kayit.get(anahtar + (int(h),))
            if r is None:
                sorunlar.append(dict(d, sorun="pakette hafta yok", hafta=h))
                continue
            for p in r.get("outcomeParts") or []:
                parcalar = [("kod", p.get("code")), ("metin", p.get("text"))]
                parcalar += [("adim", s) for s in p.get("steps") or []]
                if d["tur"] == "gunluk":
                    # Açıklama yalnız günlük planda basılır.
                    parcalar.append(("aciklama", p.get("explanation")))
                for tur, deger in parcalar:
                    g = gevsek(deger)
                    if not g:
                        continue
                    sayac[d["tur"] + "_" + tur] += 1
                    if g in metin:
                        continue
                    if d["tur"] == "yillik" and bolunmus_var(g, metin):
                        sayac["yillik_bolunmus"] += 1
                        continue
                    sorunlar.append({"dosya": d["dosya"], "tur": d["tur"], "sinif": d["sinif"], "ders": d["ders"],
                                     "yayin": d["yayin"], "hafta": h, "alan": tur, "kod": p.get("code"),
                                     "eksik": (deger or "")[:160]})
            # Haftanın MEB alanları: günlükte tamamı; yıllıkta belirli gün tamamı,
            # ölçme hücresi kısaltılır ("… (tamamı günlük planda)") → başı.
            alanlar = [("belirli_gun", r.get("specialDays"))]
            if d["tur"] == "gunluk":
                alanlar += [("olcme", r.get("assessment")), ("farklilastirma", r.get("differentiation"))]
            else:
                o = (r.get("assessment") or "").strip()
                alanlar.append(("olcme_basi", o if len(o) <= 200 else o[:max(o.rfind(" ", 0, 200), 1)]))
            for tur, deger in alanlar:
                g = gevsek(deger)
                if not g:
                    continue
                sayac[d["tur"] + "_" + tur] += 1
                if g not in metin:
                    sorunlar.append({"dosya": d["dosya"], "tur": d["tur"], "sinif": d["sinif"], "ders": d["ders"],
                                     "yayin": d["yayin"], "hafta": h, "alan": tur, "kod": None,
                                     "eksik": (deger or "")[:160]})
    json.dump({"sorunlar": sorunlar, "denetlenen": dict(sayac), "uretim_hatalari": dizin.get("hatalar", [])},
              open(a.rapor, "w", encoding="utf-8"), ensure_ascii=False, indent=1)
    print(f"PDF {len(dizin['dizin'])}, denetlenen öge {sum(sayac.values())} {dict(sayac)}")
    print(f"üretim hatası {len(dizin.get('hatalar', []))}, eksik öge {len(sorunlar)}")
    for tur, n in collections.Counter((s["tur"], s.get("alan", s.get("sorun"))) for s in sorunlar).most_common():
        print(f"   {n:>5} {tur}")
    for s in sorunlar[:15]:
        print("  ", s["dosya"], s["sinif"], s["ders"][:24], s.get("hafta"), s.get("alan"), s.get("kod"), "|", s.get("eksik", "")[:90])
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
