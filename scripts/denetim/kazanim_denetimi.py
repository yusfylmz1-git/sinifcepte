"""Paketteki kazanımları MEB öğretim programı PDF'lerine karşı denetler.

    python -I scripts/denetim/kazanim_denetimi.py --pdf-dir <program_pdf> --rapor <cikti.json>

Boru hattı (scripts/maarif) kodunu KULLANMAZ; PDF'i kendi okur
(program_pdf.py). Her ders × sınıf için:

  bulunamadi   paketteki kod hiçbir program PDF'inde yok
  baslik       kazanım başlığı programdakinden farklı
  adim         süreç bileşenleri (a, b, c...) farklı: eksik, fazla, kaymış
  eksik        programda olan kod pakette yılın hiçbir haftasında yok

Karşılaştırma `gevsek()` ile yapılır: boşluk/tire/noktalama farkı
sayılmaz, harf ve rakam farkı sayılır.
"""

from __future__ import annotations

import argparse
import collections
import json
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from program_pdf import gevsek, oku, tema_anahtari  # noqa: E402

KOK = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
PAKET = os.path.join(KOK, "assets", "data", "official_maarif_kazanimlar.json")


def kod_anahtari(kod: str) -> str:
    """'BTY.5.1.1.' / 'BTY5.1.1' / 'bty.5.1.1' -> 'BTY.5.1.1'"""
    kod = kod.strip().rstrip(".").upper().replace("İ", "İ")
    kod = re.sub(r"^([A-ZÇĞİÖŞÜ]+)(\d)", r"\1.\2", kod)
    return kod


def sinif_ve_onek(kod: str) -> tuple[str, str]:
    m = re.match(r"^(.*?)\.(\d{1,2}|[IVX]{1,4}|H)\.", kod_anahtari(kod) + ".")
    return (m.group(1), m.group(2)) if m else ("", "")


def indeks_kur(pdf_dirler: list[str], onbellek: str | None) -> dict[str, list[dict]]:
    if onbellek and os.path.exists(onbellek):
        return json.load(open(onbellek, encoding="utf-8"))
    indeks: dict[str, list[dict]] = collections.defaultdict(list)
    dosyalar = [(d, f) for d in pdf_dirler for f in sorted(os.listdir(d))]
    for pdf_dir, dosya in dosyalar:
        if not dosya.lower().endswith(".pdf"):
            continue
        try:
            kayitlar = oku(os.path.join(pdf_dir, dosya))
        except Exception as hata:  # noqa: BLE001
            print(f"  OKUNAMADI {dosya}: {hata}")
            continue
        for kod, gecisler in kayitlar.items():
            for k in gecisler:
                indeks[kod_anahtari(kod)].append({**k, "pdf": dosya})
        print(f"  {len(kayitlar):4d}  {dosya}")
    if onbellek:
        json.dump(indeks, open(onbellek, "w", encoding="utf-8"), ensure_ascii=False)
    return indeks


def adim_govdesi(adim: str) -> str:
    return re.sub(r"^\s*[a-zçğıöşü]\)\s*", "", adim)


def adim_harfi(adim: str) -> str:
    m = re.match(r"^\s*([a-zçğıöşü])\)", adim)
    return m.group(1) if m else ""


def en_uygun_gecis(gecisler: list[dict], unite: str, p_adim: list[str]) -> dict:
    """Aynı kod birden çok temada geçebilir; ünite adı ve adım örtüşmesine
    göre en uygun geçişi seç."""
    if len(gecisler) == 1:
        return gecisler[0]
    u = tema_anahtari(unite)

    def puan(g):
        t = tema_anahtari(g.get("tema"))
        tema_puani = 2 if (u and t and (u in t or t[-len(u):] == u or u[:20] in t)) else 0
        r = {gevsek(adim_govdesi(a)) for a in g["adimlar"]}
        ortusme = sum(1 for a in p_adim if a in r)
        return (tema_puani, ortusme, len(g["adimlar"]))
    return max(gecisler, key=puan)


def denetle(paket: list[dict], indeks: dict[str, list[dict]]) -> dict:
    # Her kodun tüm resmî adımları: "kayma" tespiti için (adım başka koda ait mi?)
    adim_sahibi: dict[str, set[str]] = collections.defaultdict(set)
    for kod, gecisler in indeks.items():
        for g in gecisler:
            for a in g["adimlar"]:
                adim_sahibi[gevsek(adim_govdesi(a))].add(kod)

    # Program sürümü seçimi: aynı dersin birden çok programı olabilir
    # (Ortaokul Türkçe 2024: 403 kazanım, 2026: 365, numaralar farklı). Her
    # ders × sınıf, kodlarının EN ÇOK geçtiği PDF ile karşılaştırılır;
    # sürümleri karıştırmak sahte "eksik" ve yanlış "başlık" üretiyordu.
    birincil: dict[tuple, str] = {}
    vurus: dict[tuple, collections.Counter] = collections.defaultdict(collections.Counter)
    for r in paket:
        if r.get("isHolidayWeek") or r.get("isPlaceholder"):
            continue
        anahtar = (r["gradeLevel"], r["subjectName"], r.get("publisher") or "")
        for parca in r.get("outcomeParts") or []:
            kod = kod_anahtari(parca.get("code") or "")
            for x in indeks.get(kod, []):
                if gevsek(x["baslik"]) == gevsek(parca.get("text")):
                    vurus[anahtar][x["pdf"]] += 2
                else:
                    vurus[anahtar][x["pdf"]] += 1
    for anahtar, c in vurus.items():
        birincil[anahtar] = c.most_common(1)[0][0]

    gruplar: dict[tuple, dict] = {}
    for r in paket:
        anahtar = (r["gradeLevel"], r["subjectName"], r.get("publisher") or "")
        g = gruplar.setdefault(anahtar, {
            "sinif": r["gradeLevel"], "ders": r["subjectName"], "yayin": r.get("publisher") or "",
            "program": r.get("sourceProgram") or "", "kaynak": r.get("sourcePortal") or "",
            "ders_haftasi": 0, "kodlar": set(), "sorunlar": [], "program_pdf": birincil.get(anahtar),
        })
        if r.get("isHolidayWeek") or r.get("isPlaceholder"):
            continue
        g["ders_haftasi"] += 1
        hafta = r.get("weekNumber")
        for parca in r.get("outcomeParts") or []:
            kod = kod_anahtari(parca.get("code") or "")
            if not kod:
                continue
            g["kodlar"].add(kod)
            gecisler = indeks.get(kod)
            if not gecisler and re.match(r"^(\d{1,2}|H)\.", kod):
                # MEB'in bazı yıllık planları kodu öneksiz yazıyor ("9.1.1");
                # programda aynı sonekli ve AYNI başlıklı kod aranır.
                adaylar = [k for k in indeks if k.endswith("." + kod)
                           and any(gevsek(x["baslik"]) == gevsek(parca.get("text")) for x in indeks[k])]
                if len(adaylar) == 1:
                    g["sorunlar"].append({"tur": "onek_eksik", "hafta": r.get("weekNumber"),
                                          "kod": kod, "resmi_kod": adaylar[0]})
                    kod = adaylar[0]
                    gecisler = indeks[kod]
            if not gecisler:
                g["sorunlar"].append({"tur": "bulunamadi", "hafta": hafta, "kod": kod,
                                      "paket": parca.get("text")})
                continue
            secili = [x for x in gecisler if x["pdf"] == g["program_pdf"]]
            if secili:
                gecisler = secili
            p_ham = parca.get("steps") or []
            p_adim = [gevsek(adim_govdesi(a)) for a in p_ham]
            resmi = en_uygun_gecis(gecisler, r.get("unitTitle") or "", p_adim)
            if all(gevsek(parca.get("text")) != gevsek(x["baslik"]) for x in gecisler):
                g["sorunlar"].append({"tur": "baslik", "hafta": hafta, "kod": kod,
                                      "paket": parca.get("text"), "resmi": resmi["baslik"],
                                      "pdf": resmi["pdf"]})
            if not resmi["adimlar"] and kod.startswith("TDE."):
                # TDE: tema bölümü yalnız başlığı verir; süreç bileşenleri
                # (alt kodlar ve "•" maddeleri) programın genel listesinde.
                altlar = sorted(k for k in indeks if k.startswith(kod + ".") and k.count(".") == kod.count(".") + 1)
                beklenen = []
                for k in altlar:
                    x = next((y for y in indeks[k] if y.get("duzen") == "tde_genel"), None)
                    if x:
                        beklenen.append(f"{x.get('harf', '')}) {x['kod']}. {x['baslik']} " + " ".join(x["adimlar"]))
                if beklenen:
                    resmi = dict(resmi, adimlar=beklenen)
                    gecisler = gecisler + [resmi]
            r_adim = [gevsek(adim_govdesi(a)) for a in resmi["adimlar"]]
            if p_adim == r_adim:
                harf_p = [adim_harfi(a) for a in p_ham]
                harf_r = [adim_harfi(a) for a in resmi["adimlar"]]
                if harf_p != harf_r:
                    g["sorunlar"].append({"tur": "adim_harf", "hafta": hafta, "kod": kod,
                                          "paket": harf_p, "resmi": harf_r})
                continue
            tum_resmi = {gevsek(adim_govdesi(a)) for x in gecisler for a in x["adimlar"]}
            yabanci = [a for a in p_adim if a not in tum_resmi]
            baska_koda_ait = [a for a in yabanci if adim_sahibi.get(a)]
            if baska_koda_ait:
                tur = "adim_kayma"
            elif not p_adim:
                tur = "adim_yok"
            elif not yabanci:
                tur = "adim_alt_kume"
            else:
                tur = "adim_farkli"
            g["sorunlar"].append({"tur": tur, "hafta": hafta, "kod": kod,
                                  "paket_sayi": len(p_adim), "resmi_sayi": len(r_adim),
                                  "paket": p_ham, "resmi": resmi["adimlar"],
                                  "tema": resmi.get("tema"), "pdf": resmi["pdf"]})
    for g in gruplar.values():
        onekler = {sinif_ve_onek(k) for k in g["kodlar"]}
        onekler.discard(("", ""))
        if not onekler:
            continue
        resmi_kodlar = {k for k in indeks if sinif_ve_onek(k) in onekler
                        and any(x["pdf"] == g["program_pdf"] for x in indeks[k])}
        for k in sorted(resmi_kodlar - g["kodlar"]):
            g["sorunlar"].append({"tur": "eksik", "kod": k, "resmi": indeks[k][0]["baslik"],
                                  "pdf": indeks[k][0]["pdf"]})
        g["resmi_kod_sayisi"] = len(resmi_kodlar)
    for g in gruplar.values():
        g["kodlar"] = sorted(g["kodlar"])
    return gruplar


def main() -> int:
    sys.stdout.reconfigure(encoding="utf-8")
    ap = argparse.ArgumentParser()
    ap.add_argument("--pdf-dir", nargs="+", required=True)
    ap.add_argument("--paket", default=PAKET)
    ap.add_argument("--indeks", help="indeks önbelleği (json)")
    ap.add_argument("--rapor", required=True)
    a = ap.parse_args()
    indeks = indeks_kur(a.pdf_dir, a.indeks)
    paket = json.load(open(a.paket, encoding="utf-8"))
    gruplar = denetle(paket, indeks)
    satirlar = []
    for (sinif, ders, yayin), g in sorted(gruplar.items(), key=lambda x: (x[0][0], x[0][1], x[0][2])):
        sayac = collections.Counter(s["tur"] for s in g["sorunlar"])
        durum = "TAMAM" if not g["sorunlar"] and g["kodlar"] else ("KODSUZ" if not g["kodlar"] else "SORUN")
        satirlar.append(f"{sinif:>2} {ders[:34]:<34} {yayin[:24]:<24} {g['program']:<7} "
                        f"{durum:<6} kod={len(g['kodlar']):3d}/{g.get('resmi_kod_sayisi', 0):3d} "
                        + " ".join(f"{k}={v}" for k, v in sorted(sayac.items())))
    print("\n".join(satirlar))
    json.dump({f"{k[0]}|{k[1]}|{k[2]}": v for k, v in gruplar.items()},
              open(a.rapor, "w", encoding="utf-8"), ensure_ascii=False, indent=1)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
