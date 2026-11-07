"""Paketi MEB yıllık plan Excel'lerine karşı HAFTA HAFTA denetler.

    python -I scripts/denetim/plan_denetimi.py --kaynak <excel_kok> [<excel_kok> ...] --rapor <cikti.json>

Boru hattı kodunu KULLANMAZ (Excel'i excel_plan.py okur). Her Excel
sayfası, kazanım kodu örtüşmesiyle paketteki bir ders × sınıf × okul
türüne eşlenir; eşleşme ölçülür, tahmin edilmez. Sonra her hafta için:

  kod      haftanın kazanım kodları farklı (eksik / fazla)
  adim     haftanın süreç bileşenleri farklı (eksik / fazla)
  tasima   Excel'de o hafta boş, pakette bir önceki haftanın içeriği var
  tema     tema/ünite adı farklı
  metin    haftanın kazanım+süreç metni Excel'dekinden farklı (kırpma, eksik
           cümle, karışma); gevşek karşılaştırma, benzerlik < 0.97
  hafta    Excel'deki hafta pakette yok ya da tersi

ve sayfa düzeyinde:
  pakette_yok   MEB'in planı var, pakette karşılığı yok
  kaynaksiz     pakette var, hiçbir MEB planına eşlenmedi
"""

from __future__ import annotations

import argparse
import collections
import difflib
import json
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from excel_plan import oku as excel_oku  # noqa: E402
from program_pdf import gevsek, tema_anahtari  # noqa: E402

KOK = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
PAKET = os.path.join(KOK, "assets", "data", "official_maarif_kazanimlar.json")


def cekirdek(kod: str) -> str:
    """'KİM.9.1.1' / 'KIM9.1.1' / '9.1.1.' -> '9.1.1';  'T.D.5.3' -> 'D.5.3'.

    Önek düşen MEB dosyalarıyla karşılaştırma için harf öneki atılır;
    Türkçe beceri harfi (D/O/K/Y) ayırt edici olduğu için korunur."""
    k = kod.strip().rstrip(".").upper()
    m = re.match(r"^T\.([DOKY])\.(.*)$", k)
    if m:
        return f"{m.group(1)}.{m.group(2)}"
    return re.sub(r"^[A-ZÇĞİÖŞÜ]+\.?(?=(\d|H\.|[IVX]+\.))", "", k)


def tam_kod(kod: str) -> str:
    """'TDE9.1.1.' -> 'TDE.9.1.1'; önek varsa korunur."""
    k = kod.strip().rstrip(".").upper()
    return re.sub(r"^([A-ZÇĞİÖŞÜ]+)(\d)", r"\1.\2", k)


def onekli(kod: str) -> bool:
    return bool(re.match(r"^[A-ZÇĞİÖŞÜ]", kod.strip().upper())) and not re.match(r"^H\.\d", kod.strip().upper())


def kelimeler(metin: str) -> collections.Counter:
    return collections.Counter(w for w in (gevsek(x) for x in re.split(r"\s+", metin or "")) if w)


def adim_govdesi(a: str) -> str:
    return gevsek(re.sub(r"^\s*[a-zçğıöşü]\)\s*", "", a))


def excel_haftalari(sayfa: dict) -> dict[str, dict]:
    """Aynı haftaya ait satırları birleştir (MEB bir haftayı kazanım başına
    ayrı satıra bölebiliyor)."""
    out: dict[str, dict] = {}
    for h in sayfa["haftalar"]:
        w = out.setdefault(h["bas"], {"bas": h["bas"], "kodlar": [], "adimlar": [], "tema": h["tema"],
                                      "saat": h["saat"], "etiket": h["etiket"], "bos": True})
        for k in h["kodlar"]:
            if k not in w["kodlar"]:
                w["kodlar"].append(k)
        w["adimlar"].extend(a for a in h["adimlar"] if a not in w["adimlar"])
        if h["metin"].strip():
            w["bos"] = False
            if h["metin"] not in w.setdefault("metinler", []):
                w["metinler"].append(h["metin"])
    return out


def paket_gruplari(paket: list[dict]) -> dict[tuple, dict]:
    g: dict[tuple, dict] = {}
    for r in paket:
        k = (r["gradeLevel"], r["subjectName"], r.get("publisher") or "")
        d = g.setdefault(k, {"haftalar": {}, "cekirdekler": set(), "tamlar": set(), "izler": set(),
                             "program": r.get("sourceProgram") or ""})
        iz = gevsek(r.get("outcomeDescription"))[:40]
        if len(iz) >= 30 and not (r.get("isHolidayWeek") or r.get("isPlaceholder")):
            d["izler"].add(iz)
        bas = (r.get("dateRange") or {}).get("startDate")
        if bas:
            d["haftalar"][bas] = r
        if not (r.get("isHolidayWeek") or r.get("isPlaceholder")):
            for p in r.get("outcomeParts") or []:
                if p.get("code"):
                    d["cekirdekler"].add(cekirdek(p["code"]))
                    d["tamlar"].add(tam_kod(p["code"]))
    return g


def okul_turu_puani(dosya: str, yayin: str) -> int:
    """Kod kümesi aynı iki plan (Türkçe 8 MEB / Hecce) dosya adındaki
    okul türü ya da yayınevi sözcüğüyle ayrılır; adında yayınevi geçmeyen
    dosya etiketsiz gruba gider."""
    d, y = tema_anahtari(dosya), tema_anahtari(yayin)
    for ad in ("fen", "anadolu", "sosyalbilimler", "hecce", "ada", "imamhatip", "islam1", "islam2"):
        if ad in y:
            return 1 if ad in d else -1
    return 0


def main() -> int:
    sys.stdout.reconfigure(encoding="utf-8")
    ap = argparse.ArgumentParser()
    ap.add_argument("--kaynak", nargs="+", required=True)
    ap.add_argument("--paket", default=PAKET)
    ap.add_argument("--rapor", required=True)
    a = ap.parse_args()

    paket = json.load(open(a.paket, encoding="utf-8"))
    gruplar = paket_gruplari(paket)
    eslenen_gruplar: set[tuple] = set()
    sayfa_raporlari = []

    dosyalar = []
    for kok in a.kaynak:
        for dp, _, fs in os.walk(kok):
            if "_zip" in dp:
                continue
            dosyalar += [os.path.join(dp, f) for f in sorted(fs) if f.lower().endswith((".xls", ".xlsx"))]

    for yol in dosyalar:
        try:
            sayfalar = excel_oku(yol)
        except Exception as hata:  # noqa: BLE001
            sayfa_raporlari.append({"dosya": yol, "hata": f"okunamadı: {hata}"})
            continue
        for s in sayfalar:
            rap = {"dosya": os.path.relpath(yol, KOK), "sayfa": s["sayfa"], "sinif": s.get("sinif")}
            if "hata" in s:
                rap["hata"] = s["hata"]
                sayfa_raporlari.append(rap)
                continue
            haftalar = excel_haftalari(s)
            tum_kodlar = [k for w in haftalar.values() for k in w["kodlar"]]
            # Önek karşılaştırması: Excel kodları önekliyse TAM kodla eşle
            # (TDB.1.2.1 ile BEO.1.2.1 çakışmasın); öneksizse çekirdekle.
            tam_mod = bool(tum_kodlar) and sum(onekli(k) for k in tum_kodlar) * 2 > len(tum_kodlar)
            kodla = tam_kod if tam_mod else cekirdek
            anahtar = "tamlar" if tam_mod else "cekirdekler"
            ex_cek = {kodla(k) for k in tum_kodlar}
            ex_iz = {gevsek("\n".join(w.get("metinler", [])))[:40] for w in haftalar.values()}
            ex_iz = {x for x in ex_iz if len(x) >= 30}
            rap["esleme"] = "kod" if ex_cek else "metin"
            if not ex_cek and not ex_iz:
                rap["hata"] = "kazanım metni yok"
                rap["hafta_sayisi"] = len(haftalar)
                sayfa_raporlari.append(rap)
                continue
            adaylar = []
            for gk, gd in gruplar.items():
                if s.get("sinif") and s["sinif"] != "H" and str(gk[0]) != s["sinif"]:
                    continue
                if ex_cek:
                    if not gd[anahtar]:
                        continue
                    kes = len(ex_cek & gd[anahtar])
                    birlesim = len(ex_cek | gd[anahtar])
                else:
                    # Kodsuz eski programlar (DKAB 4-8-12 vb.): hafta metinlerinin
                    # ilk 40 harfi parmak izi olarak eşlenir.
                    kes = len(ex_iz & gd["izler"])
                    birlesim = len(ex_iz | gd["izler"])
                if not kes:
                    continue
                jac = kes / birlesim
                adaylar.append((round(jac, 3), okul_turu_puani(yol, gk[2]), gk))
            adaylar.sort(reverse=True)
            if not adaylar or adaylar[0][0] < 0.3:
                rap["durum"] = "pakette_yok"
                rap["en_yakin"] = [f"{x[2]} j={x[0]}" for x in adaylar[:2]]
                rap["kod_sayisi"] = len(ex_cek) or len(ex_iz)
                sayfa_raporlari.append(rap)
                continue
            jac, _, gk = adaylar[0]
            ayni_puan = [x[2] for x in adaylar if x[0] == jac and x[1] == adaylar[0][1]]
            for x in ayni_puan:
                eslenen_gruplar.add(x)
            rap.update({"durum": "eslendi", "grup": list(gk), "jaccard": jac,
                        "esit_aday": [list(x) for x in ayni_puan[1:]]})
            gd = gruplar[gk]
            sorunlar = []
            for bas, w in sorted(haftalar.items()):
                r = gd["haftalar"].get(bas)
                if r is None:
                    sorunlar.append({"tur": "hafta", "bas": bas, "not": "Excel'de var, pakette yok",
                                     "kodlar": w["kodlar"]})
                    continue
                if r.get("isHolidayWeek"):
                    if w["kodlar"]:
                        sorunlar.append({"tur": "hafta", "bas": bas, "not": "pakette tatil, Excel'de ders",
                                         "kodlar": w["kodlar"]})
                    continue
                p_kod = [kodla(p["code"]) for p in r.get("outcomeParts") or [] if p.get("code")]
                e_kod = [kodla(k) for k in w["kodlar"]]
                if w["bos"] and p_kod:
                    sorunlar.append({"tur": "tasima", "bas": bas, "paket": p_kod})
                    continue
                if set(p_kod) != set(e_kod):
                    sorunlar.append({"tur": "kod", "bas": bas, "eksik": sorted(set(e_kod) - set(p_kod)),
                                     "fazla": sorted(set(p_kod) - set(e_kod))})
                p_ad = collections.Counter(adim_govdesi(x) for p in r.get("outcomeParts") or []
                                           for x in p.get("steps") or [])
                e_ad = collections.Counter(adim_govdesi(x) for x in w["adimlar"])
                if p_ad != e_ad:
                    eksik = list((e_ad - p_ad).elements())
                    fazla = list((p_ad - e_ad).elements())
                    sorunlar.append({"tur": "adim", "bas": bas, "eksik_sayi": len(eksik),
                                     "fazla_sayi": len(fazla),
                                     "eksik": [x for x in w["adimlar"] if adim_govdesi(x) in eksik][:6],
                                     "fazla": [x for p in r.get("outcomeParts") or [] for x in p.get("steps") or []
                                               if adim_govdesi(x) in fazla][:6]})
                # Sıra farkını saymamak için kelime çantası: Excel'de olup pakette
                # olmayan kelime = öğretmene ulaşmayan MEB metni.
                e_k = kelimeler("\n".join(w.get("metinler", [])))
                # Paket metni YAPIDAN kurulur: `outcomeDescription` gösterim için
                # kırpılmış olabilir ve kırpılan kelimeler sahte "eksik" sayılıyordu.
                p_k = kelimeler(" ".join(
                    " ".join([p.get("code") or "", p.get("text") or ""] + list(p.get("steps") or [])
                             + [p.get("explanation") or ""])
                    for p in r.get("outcomeParts") or []) or r.get("outcomeDescription"))
                if e_k and p_k:
                    eksik = e_k - p_k
                    fazla = p_k - e_k
                    n_e, n_f, n = sum(eksik.values()), sum(fazla.values()), sum(e_k.values())
                    if n_e > max(2, 0.03 * n) or n_f > max(2, 0.03 * n):
                        sorunlar.append({"tur": "metin", "bas": bas, "excel_kelime": n,
                                         "eksik_kelime": n_e, "fazla_kelime": n_f,
                                         "eksik_ornek": [x for x, _ in eksik.most_common(8)],
                                         "fazla_ornek": [x for x, _ in fazla.most_common(8)]})
                if w["tema"] and tema_anahtari(w["tema"]) not in tema_anahtari(r.get("unitTitle")) \
                        and tema_anahtari(r.get("unitTitle")) not in tema_anahtari(w["tema"]):
                    sorunlar.append({"tur": "tema", "bas": bas, "excel": w["tema"][:80],
                                     "paket": (r.get("unitTitle") or "")[:80]})
            rap["hafta_sayisi"] = len(haftalar)
            rap["sayac"] = dict(collections.Counter(x["tur"] for x in sorunlar))
            rap["sorunlar"] = sorunlar
            sayfa_raporlari.append(rap)

    kaynaksiz = [list(k) for k, v in gruplar.items() if k not in eslenen_gruplar and v["cekirdekler"]]
    kodsuz = [list(k) for k, v in gruplar.items() if not v["cekirdekler"]]
    json.dump({"sayfalar": sayfa_raporlari, "kaynaksiz": kaynaksiz, "kodsuz_gruplar": kodsuz},
              open(a.rapor, "w", encoding="utf-8"), ensure_ascii=False, indent=1)

    for r in sayfa_raporlari:
        ad = f"{os.path.basename(r['dosya'])[:38]:<38} {str(r.get('sayfa'))[:14]:<14}"
        if r.get("hata"):
            print(f"HATA   {ad} {r['hata']}")
        elif r.get("durum") == "pakette_yok":
            print(f"YOK    {ad} kod={r['kod_sayisi']} en yakın: {r['en_yakin'][:1]}")
        else:
            g = r["grup"]
            print(f"{'TAMAM' if not r['sayac'] else 'SORUN':<6} {ad} -> {g[0]:>2} {g[1][:22]:<22} {g[2][:18]:<18} "
                  f"j={r['jaccard']:.2f} {r['sayac']}")
    print("\nKAYNAKSIZ (pakette var, MEB planına eşlenmedi):")
    for k in sorted(kaynaksiz):
        print("  ", k)
    print("KODSUZ (kazanım kodu taşımayan gruplar):", len(kodsuz))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
