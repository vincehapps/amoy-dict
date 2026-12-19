#!/usr/bin/env python3
"""Build the Amoy Bible app dataset.

Reads books and verse timings from the Amoy Audio Bible site, reads the
traditional and simplified Chinese text and the English ESV text from the
local SWORD modules, and writes small per-book JSON files for the Flutter app.
"""
import concurrent.futures
import json
import os
import re
import sys
import time
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
APP = ROOT / "bible-app"
OUT = APP / "assets" / "data"
CACHE = Path("/tmp/amoy-chapter-data")
SITE = "https://mylists.techtools.ph/amoy"
AUDIO_BASE = "https://mylists.techtools.ph/amoy/bible-audio/"
SWORD_DIR = ROOT / "sword" / "modules" / "texts" / "ztext"

CJK = r"\u3400-\u9fff\uf900-\ufaff"
PUNCT = r"，。；：！？、（）「」『』《》〈〉…—·"


def clean_en(text: str) -> str:
    text = text.replace("\r", " ").replace("\n", " ")
    text = re.sub(r"<[^>]+>", "", text)
    text = re.sub(r"\s+", " ", text)
    return text.strip()


def clean_zh(text: str) -> str:
    text = text.replace("\u3000", " ").replace("\r", " ").replace("\n", " ")
    text = re.sub(r"\s+", " ", text).strip()
    text = re.sub(rf"(?<=[{CJK}])\s+(?=[{CJK}])", "", text)
    text = re.sub(rf"\s*([{PUNCT}])\s*", r"\1", text)
    text = re.sub(rf"([{PUNCT}])\s+", r"\1", text)
    return text.strip()


def fetch_json(url: str, dest: Path | None = None, retries: int = 3):
    if dest and dest.exists() and dest.stat().st_size > 0:
        try:
            return json.loads(dest.read_text(encoding="utf-8"))
        except Exception:
            pass
    last = None
    for attempt in range(retries):
        try:
            safe_url = urllib.parse.quote(url, safe=":/?&=%#")
            req = urllib.request.Request(safe_url, headers={"User-Agent": "AmoyBibleBuilder/1.0"})
            with urllib.request.urlopen(req, timeout=30) as r:
                data = r.read()
            parsed = json.loads(data.decode("utf-8"))
            if dest:
                dest.parent.mkdir(parents=True, exist_ok=True)
                dest.write_bytes(data)
            return parsed
        except Exception as exc:  # noqa: BLE001
            last = exc
            time.sleep(1.5 * (attempt + 1))
    raise RuntimeError(f"Failed to fetch {url}: {last}")


def load_sword_module(name: str):
    sys.path.insert(0, str(ROOT / ".venv" / "lib" / "python3.11" / "site-packages"))
    from pysword.bible import SwordBible

    path = SWORD_DIR / name / ""
    return SwordBible(
        str(path),
        versification="nrsv",
        encoding="utf-8",
        source_type="OSIS",
        block_type="BOOK",
        compress_type="ZIP",
    )


def main():
    CACHE.mkdir(parents=True, exist_ok=True)
    OUT.mkdir(parents=True, exist_ok=True)
    books = fetch_json(f"{SITE}/books.json", CACHE / "books.json")
    print(f"Books: {len(books)}")

    trad = load_sword_module("chiun")
    simp = load_sword_module("chiuns")
    esv = load_sword_module("esvlite")
    trad_books = trad.get_structure().get_books()
    simp_books = simp.get_structure().get_books()
    esv_books = esv.get_structure().get_books()
    trad_names = [b.name for b in trad_books["ot"] + trad_books["nt"]]
    simp_names = [b.name for b in simp_books["ot"] + simp_books["nt"]]
    esv_names = [b.name for b in esv_books["ot"] + esv_books["nt"]]

    tasks = []
    for book in books:
        pad = book.get("chapterPad") or 2
        for ch in range(1, book["chapters"] + 1):
            key = f"{book['folder']}-{str(ch).zfill(pad)}"
            tasks.append((book, ch, key))

    def get_chapter(task):
        book, ch, key = task
        return fetch_json(f"{SITE}/data/{key}.json", CACHE / f"{key}.json")

    chapters_data = {}
    with concurrent.futures.ThreadPoolExecutor(max_workers=12) as ex:
        for (book, ch, key), data in zip(tasks, ex.map(get_chapter, tasks)):
            chapters_data[(book["number"], ch)] = data
    print(f"Fetched {len(chapters_data)} chapters")

    meta_books = []
    missing_verses = 0
    missing_times = 0
    # Manual timing overrides for chapters whose published timings do not
    # line up with the audio. Loaded from timing_overrides.json (per verse).
    overrides_path = Path(__file__).parent / "timing_overrides.json"
    timing_overrides = {}
    if overrides_path.exists():
        raw_overrides = json.loads(overrides_path.read_text(encoding="utf-8"))
        for book_num, chapters in raw_overrides.items():
            for ch_num, verses in chapters.items():
                timing_overrides[(int(book_num), int(ch_num))] = {
                    int(v["v"]): (v.get("s"), v.get("e")) for v in verses
                }
    for book in books:
        num = book["number"]
        # SWORD and the site use the same book order (1..66).
        trad_name = trad_names[num - 1]
        simp_name = simp_names[num - 1]
        esv_name = esv_names[num - 1]
        chapter_list = []
        for ch in range(1, book["chapters"] + 1):
            site = chapters_data.get((num, ch), {})
            verses = []
            for verse in site.get("verses", []):
                v = verse["verse"]
                try:
                    t = trad.get(books=[trad_name], chapters=ch, verses=v)
                except Exception:
                    t = ""
                try:
                    s = simp.get(books=[simp_name], chapters=ch, verses=v)
                except Exception:
                    s = ""
                try:
                    en = esv.get(books=[esv_name], chapters=ch, verses=v)
                except Exception:
                    en = ""
                t = clean_zh(t) if t else ""
                s = clean_zh(s) if s else ""
                en = clean_en(en) if en else ""
                if not t or not s:
                    missing_verses += 1
                    fallback = clean_zh(verse.get("zh") or "")
                    if not t:
                        t = fallback
                    if not s:
                        s = fallback
                start = verse.get("start")
                end = verse.get("end")
                override = timing_overrides.get((num, ch), {}).get(v)
                if override is not None:
                    start, end = override
                if start is None or end is None:
                    missing_times += 1
                verses.append({
                    "v": v,
                    "s": start,
                    "e": end,
                    "t": t,
                    "z": s,
                    "en": en,
                })
            chapter_list.append({
                "c": ch,
                "file": site.get("audio_url") or "",
                "verses": verses,
            })
        meta_books.append({
            "n": num,
            "en": book["en"],
            "zh": book.get("zh", ""),
            "testament": book["testament"],
            "folder": book["folder"],
            "chapters": book["chapters"],
            "audioChapters": book.get("audioChapters", []),
        })
        out_path = OUT / f"{num:02d}.json"
        out_path.write_text(
            json.dumps({"n": num, "chapters": chapter_list}, ensure_ascii=False, separators=(",", ":")),
            encoding="utf-8",
        )
        if num % 10 == 0 or num == 66:
            print(f"Built book {num} {book['en']}")

    (OUT / "books.json").write_text(
        json.dumps({"audioBase": AUDIO_BASE, "books": meta_books}, ensure_ascii=False, separators=(",", ":")),
        encoding="utf-8",
    )
    total = sum(p.stat().st_size for p in OUT.glob("*.json"))
    print(f"Done. Missing verses: {missing_verses}, missing timestamps: {missing_times}, data size: {total/1e6:.1f} MB")


if __name__ == "__main__":
    main()
