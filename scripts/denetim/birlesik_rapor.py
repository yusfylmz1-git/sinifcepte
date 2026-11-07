"""PDF denetiminin bulgularını MEB yıllık planıyla sınıflandırır.

    python -I scripts/denetim/birlesik_rapor.py --kazanim <yeni_kazanim.json>
        --plan <yeni_plan.json> --paket <paket.json> --rapor <cikti.json>

Paketle program PDF'i arasındaki her fark iki sınıftan birine girer:

  paket_hatasi   paket MEB yıllık planındaki metni de taşımıyor -> bizim hata
  meb_farki      paket MEB yıllık planıyla AYNI; fark MEB'in yıllık planı
                 ile programı arasında -> MEB'in kendi tutarsızlığı,
                 kullanıcıya raporlanır, sessizce düzeltilmez

Karşılaştırma `gevsek` metinle ve İÇERME üzerinden yapılır: paketteki
başlık ve adımların her biri haftanın Excel metninde geçiyor mu?
"""

from __future__ import annotations

import argparse
import collections
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from excel_plan import oku as excel_oku  # noqa: E402
from plan_denetimi import excel_haftalari  # noqa: E402
from program_pdf import gevsek  # noqa: E402

KESIN = {"baslik", "adim_kayma", "adim_farkli", "onek_eksik"}


def main() -> int:
    sys.stdout.reconfigure(encoding="utf-8")
    ap = argparse.ArgumentParser()
    ap.add_argument("--kazanim", required=True)
    ap.add_argument("--plan", required=True)
    ap.add_argument("--paket", required=True)
    ap.add_argument("--rapor", required=True)
    a = ap.parse_args()

    kaz = json.load(open(a.kazanim, encoding="utf-8"))
    plan = json.load(open(a.plan, encoding="utf-8"))
    paket = json.load(open(a.paket, encoding="utf-8"))

    # grup -> hafta -> paket kaydı
    kayit = collections.defaultdict(dict)
    for r in paket:
        kayit[(r["gradeLevel"], r["subjectName"], r.get("publisher") or "")][r["weekNumber"]] = r

    # grup -> (dosya, sayfa) eşlemesi plan denetiminden
    esleme: dict[tuple, tuple[str, str]] = {}
    for s in plan["sayfalar"]:
        if s.get("durum") == "eslendi":
            esleme[tuple(s["grup"])] = (s["dosya"], s["sayfa"])
            for g in s.get("esit_aday") or []:
                esleme.setdefault(tuple(g), (s["dosya"], s["sayfa"]))

    onbellek: dict[str, list[dict]] = {}

    def excel_hafta(grup: tuple, bas: str) -> str | None:
        if grup not in esleme:
            return None
        dosya, sayfa = esleme[grup]
        if dosya not in onbellek:
            onbellek[dosya] = excel_oku(dosya)
        for sh in onbellek[dosya]:
            if sh["sayfa"] == sayfa and "haftalar" in sh:
                w = excel_haftalari(sh).get(bas)
                return gevsek("\n".join(w.get("metinler", []))) if w else ""
        return None

    sonuc = collections.Counter()
    satirlar = []
    for anahtar, g in kaz.items():
        grup = (g["sinif"], g["ders"], g["yayin"])
        for s in g["sorunlar"]:
            if s["tur"] not in KESIN:
                continue
            r = kayit[grup].get(s.get("hafta"))
            ex = excel_hafta(grup, (r or {}).get("dateRange", {}).get("startDate", "")) if r else None
            if ex is None:
                sinif = "excel_yok"
            else:
                parca = next((p for p in (r.get("outcomeParts") or [])
                              if (p.get("code") or "").replace(".", "") .upper().endswith(
                                  s["kod"].replace(".", "").upper()[-6:])), None)
                metinler = []
                if parca:
                    metinler = [parca.get("text") or ""] + list(parca.get("steps") or [])
                icerik = all(gevsek(m) in ex for m in metinler if gevsek(m))
                sinif = "meb_farki" if (parca and icerik) else "paket_hatasi"
            sonuc[(g["ders"], s["tur"], sinif)] += 1
            satirlar.append({"grup": list(grup), "hafta": s.get("hafta"), "kod": s["kod"],
                             "tur": s["tur"], "sinif": sinif,
                             "paket": s.get("paket"), "resmi": s.get("resmi")})

    json.dump(satirlar, open(a.rapor, "w", encoding="utf-8"), ensure_ascii=False, indent=1)
    toplam = collections.Counter(x["sinif"] for x in satirlar)
    print("Sınıflandırma:", dict(toplam))
    for (ders, tur, sinif), n in sorted(sonuc.items(), key=lambda x: -x[1])[:40]:
        print(f"{n:5d}  {sinif:<13} {tur:<12} {ders}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
