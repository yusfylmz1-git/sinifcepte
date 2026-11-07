"""Seçmeli plan kapısı: üreticinin programdan okuduğu kazanımlar, denetimin
BAĞIMSIZ program okuyucusuyla (program_pdf.oku) birebir tutmalı.

    python -I scripts/denetim/secmeli_kapisi.py --secmeli <secmeli.json> --pdf-dir <program_pdf> \
        --onayli <secmeli_onayli.json>

MEB seçmeliler için yıllık plan yayımlamıyor; tek kaynak öğretim programı.
Üretici (scripts/maarif/secmeli_programdan.py) ile bu kapı aynı PDF'i iki ayrı
kodla okur. Bir dersin kazanım KODU, METNİ ve SÜREÇ BİLEŞENLERİ iki okumada
aynı değilse o ders onaylı dosyaya GİRMEZ: yanlış plan basmaktansa plan yok.
"""

from __future__ import annotations

import argparse
import collections
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from program_pdf import gevsek, oku  # noqa: E402


def main() -> int:
    sys.stdout.reconfigure(encoding="utf-8")
    ap = argparse.ArgumentParser()
    ap.add_argument("--secmeli", required=True)
    ap.add_argument("--pdf-dir", required=True)
    ap.add_argument("--onayli", required=True)
    a = ap.parse_args()

    kayitlar = json.load(open(a.secmeli, encoding="utf-8"))
    dersler: dict[tuple[str, str], list[dict]] = collections.defaultdict(list)
    for r in kayitlar:
        dersler[(r["subjectName"], r["sourceFile"])].append(r)

    onayli: list[dict] = []
    okunan: dict[str, dict] = {}
    for (ad, dosya), rs in sorted(dersler.items()):
        if dosya not in okunan:
            okunan[dosya] = oku(os.path.join(a.pdf_dir, dosya))
        resmi = okunan[dosya]
        onek = rs[0]["outcomeParts"][0]["code"].split(".")[0]
        uretilen: dict[str, dict] = {}
        for r in rs:
            for p in r["outcomeParts"]:
                uretilen.setdefault(p["code"], p)
        resmi_kodlar = {k for k in resmi if k.split(".")[0] == onek}
        sorunlar = []
        if set(uretilen) != resmi_kodlar:
            eksik = sorted(resmi_kodlar - set(uretilen))
            fazla = sorted(set(uretilen) - resmi_kodlar)
            sorunlar.append(f"kod farkı: eksik {eksik[:6]} fazla {fazla[:6]}")
        for kod in sorted(set(uretilen) & resmi_kodlar):
            p = uretilen[kod]
            # MEB'in PDF'i bir kodu iki yerde farklı yazabiliyor (ÇAPU.5.1.1:
            # yanlış etiketli sayfada 2 adım, kendi 1. ünitesinde 3 adım).
            # Kodun KENDİ ünitesindeki geçiş esastır; farklılık raporlanır.
            unite_no = kod.split(".")[2]
            gecisler = resmi[kod]
            # Kendi ünitesinde de iki geçiş olabilir: programın "yapıyı
            # tanıtan" örnek sayfası (RİHO.5.1.2: 1 adım) belgede asıl
            # üniteden ÖNCE gelir; sonuncusu esastır.
            kendi = [x for x in gecisler if (x.get("tema") or "").strip().startswith(f"{unite_no}.")]
            g = kendi[-1] if kendi else gecisler[-1]
            if len({(gevsek(x.get("baslik", "")), len(x.get("adimlar", []))) for x in gecisler}) > 1:
                print(f"   not: {kod} MEB'in PDF'inde {len(gecisler)} farklı yazımla geçiyor; kendi ünitesindeki esas")
            if gevsek(p["text"]) != gevsek(g.get("baslik", "")):
                sorunlar.append(f"{kod} metin: '{p['text'][:50]}' / '{g.get('baslik', '')[:50]}'")
            if [gevsek(x) for x in p["steps"]] != [gevsek(x) for x in g.get("adimlar", [])]:
                sorunlar.append(f"{kod} adım: {len(p['steps'])} / {len(g.get('adimlar', []))}")
        if sorunlar:
            print(f"RED    {ad} ({len(uretilen)} kazanım, programda {len(resmi_kodlar)})")
            for s in sorunlar[:8]:
                print("         ", s)
        else:
            print(f"ONAY   {ad} ({len(uretilen)} kazanım)")
            onayli += rs
    json.dump(onayli, open(a.onayli, "w", encoding="utf-8"), ensure_ascii=False, indent=1)
    print(f"Onaylı: {len(onayli)} kayıt -> {a.onayli}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
