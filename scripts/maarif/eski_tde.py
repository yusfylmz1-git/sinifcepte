"""
SınıfCepte - Eski (2018) Türk Dili ve Edebiyatı öğretim programından
Yazma (B) ve Sözlü İletişim (C) kazanımları.

12. sınıf hâlâ eski programda ve MEB'in 2026-27 yıllık planı bu
kazanımları YAZMIYOR, programa gönderiyor:

    "C.1.2 -C.1.17 kazanım ve açıklamaları için bkz. EK 6"
    "B.1-B.12 kazanım ve açıklamaları için bkz. EK 5"

Önce bu cümle bozuk bir kazanım gibi pakete giriyordu (kod "C.1.2", metin
"-C.1.17 kazanım ve…"). Gönderilen kazanımlar programın kendisinden
açılır; her biri programdaki metni ve açıklamalarıyla gelir, uydurulmaz.

    python scripts/maarif/eski_tde.py <program.pdf>   # okunanları listeler
"""

from __future__ import annotations

import re
import sys
import unicodedata

# Programda kod ile numara arasında boşluk var: "C.1. 2." -> "C.1.2"
_GIRIS = re.compile(r"^\s*(B\.\s*\d{1,2}|[AC]\.\s*\d{1,2}\.\s*\d{1,2})\.\s+(\S.*)$")

# Planın "(Kazanım açıklamaları için bkz. EK 2)" notu: kazanımlar planda
# yazılı, açıklamaları programda.
EK_ACIKLAMA = re.compile(r"\(?\s*Kazanım\s+açıklamaları\s+için\s+bkz\.?\s*EK\s*(\d+)\s*\)?", re.IGNORECASE)
_HARFLI = re.compile(r"^\s*([a-zçğıöşü])\.\s+(\S.*)$")

EK_ATIF = re.compile(
    r"([BC])\.(\d{1,2}(?:\.\d{1,2})?)\s*[-–]\s*\1\.(\d{1,2}(?:\.\d{1,2})?)\s*"
    r"kazanım\s+ve\s+açıklamaları\s+için\s+bkz\.?\s*EK\s*(\d+)",
    re.IGNORECASE,
)


def _metin(pdf_yolu: str) -> str:
    import pymupdf  # yalnızca eski program açılırken gerekir

    doc = pymupdf.open(pdf_yolu)
    t = "\n".join(p.get_text() for p in doc)
    t = unicodedata.normalize("NFC", t).replace("\xad", "")
    return re.sub(r"[ -​ ]", " ", t)


def kazanimlar(pdf_yolu: str) -> dict[str, dict]:
    """{"C.1.2": {"code", "text", "steps", "explanation"}, ...}"""
    t = _metin(pdf_yolu)
    # İçindekiler de "A) OKUMA" içerir; asıl bölüm SONDAKİDİR.
    bas = t.rfind("A) OKUMA")
    son = t.find("ÜNİTE, SÜRE", bas)
    if bas < 0 or son < 0:
        raise ValueError(f"{pdf_yolu}: Yazma / Sözlü İletişim bölümü bulunamadı")
    son = t.rfind("\n", bas, son)  # "3.3. ÜNİTE, SÜRE…" satırının numarası da dışarıda
    satirlar = [s.rstrip() for s in t[bas:son].split("\n")
                if s.strip() and not re.fullmatch(r"\s*\d{1,3}\s*", s)]

    out: dict[str, dict] = {}
    kayit: dict | None = None
    baslik_acik = False
    for s in satirlar:
        m = _GIRIS.match(s)
        if m:
            kod = re.sub(r"\s+", "", m.group(1))
            kayit = {"code": kod, "text": m.group(2).strip(), "steps": [], "explanation": ""}
            out[kod] = kayit
            baslik_acik = not kayit["text"].endswith(".")
            continue
        harfler = [c for c in s if c.isalpha()]
        if re.match(r"^\s*[A-Z]\)", s) or (harfler and len(s) < 90
                                           and sum(c.isupper() for c in harfler) >= 0.9 * len(harfler)):
            # Bölüm başlığı ("C) SÖZLÜ İLETİŞİM", "2. DİNLEME", "2. ÖYKÜLEYİCİ
            # METİNLER"): kayıt kapanır, başlık açıklamaya yazılmaz.
            kayit = None
            continue
        if kayit is None:
            continue
        if baslik_acik:
            kayit["text"] = f"{kayit['text']} {s.strip()}"
            baslik_acik = not s.rstrip().endswith(".")
            continue
        h = _HARFLI.match(s)
        if h:
            kayit["steps"].append(f"{h.group(1)}) {h.group(2).strip()}")
        elif kayit["steps"]:
            kayit["steps"][-1] = f"{kayit['steps'][-1]} {s.strip()}"
        else:
            kayit["explanation"] = f"{kayit['explanation']} {s.strip()}".strip()
    for k in out.values():
        k["text"] = re.sub(r"\s+", " ", k["text"]).strip()
        k["steps"] = [re.sub(r"\s+", " ", x).strip() for x in k["steps"]]
    return out


def _sira(kod: str) -> tuple[int, ...]:
    return tuple(int(x) for x in re.findall(r"\d+", kod))


def ataflari_ac(metin: str, program: dict[str, dict]) -> tuple[list[dict], list[str]]:
    """Metindeki "X-Y kazanım ve açıklamaları için bkz. EK n" atıflarını
    programdaki kazanımlara açar. Döner: (kazanımlar, eksik kodlar)."""
    out: list[dict] = []
    eksik: list[str] = []
    onceki_grup = None
    for m in EK_ATIF.finditer(metin):
        harf, ilk, son, ek = m.group(1).upper(), m.group(2), m.group(3), m.group(4)
        onek = f"{harf}." + (ilk.rsplit(".", 1)[0] + "." if "." in ilk else "")
        if "." in son and not son.startswith(ilk.rsplit(".", 1)[0] + "."):
            eksik.append(m.group(0))
            continue
        bas_no, son_no = int(ilk.rsplit(".", 1)[-1]), int(son.rsplit(".", 1)[-1])
        g = re.search(r"([A-ZÇĞİÖŞÜ][A-ZÇĞİÖŞÜ ()/-]*KAZANIMLARI)\s*$", metin[:m.start()])
        # Aynı başlığın altındaki ikinci atıf ("… C.2.1-C.2.8 … EK 6") başlığı tekrar etmez.
        grup = g.group(1).strip() if g else onceki_grup
        onceki_grup = grup
        for no in range(bas_no, son_no + 1):
            kod = f"{onek}{no}"
            k = program.get(kod)
            if k is None:
                eksik.append(kod)
                continue
            if any(x["code"] == kod for x in out):
                continue
            parca = {"code": kod, "text": k["text"], "steps": list(k["steps"]),
                     "programRef": f"EK {ek}"}
            if k["explanation"]:
                parca["explanation"] = k["explanation"]
            if grup:
                parca["groupTitle"] = grup
            out.append(parca)
    return out, eksik


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    p = kazanimlar(sys.argv[1])
    for kod in sorted(p, key=lambda k: (k[0], _sira(k))):
        k = p[kod]
        print(kod, "|", k["text"], "|", len(k["steps"]), "madde", "|", k["explanation"][:60])
