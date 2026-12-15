#!/usr/bin/env node
// Build the dictionary dataset from `pdftotext -bbox-layout` output.
//
// The 1883 scan has a two-column layout. The PDF text layer carries the Latin
// (English + Amoy romanization) text; the Chinese characters are image glyphs
// with a broken encoding, so only their garbled artifacts come through. Those
// artifacts are filtered out here, and the app links to the original scan.
import fs from "node:fs";
import path from "node:path";

const SRC = process.argv[2] ?? "data/raw/dict-bbox.html";
const OUT = process.argv[3] ?? "public/dictionary.json";
const RAW_OUT = "data/raw/entries-raw.jsonl";

const FIRST_PAGE = 15; // printed page 1
const LAST_PAGE = 612; // printed page 598; the appendix and errata follow
const PAGE_OFFSET = 14; // pdf page - 14 = printed page
const IA_ID = "cu31924023550878";

const html = fs.readFileSync(SRC, "utf8");

function decode(s) {
  return s
    .replace(/&#x([0-9a-f]+);/gi, (_, h) => String.fromCodePoint(parseInt(h, 16)))
    .replace(/&#(\d+);/g, (_, d) => String.fromCodePoint(parseInt(d, 10)))
    .replace(/&quot;/g, '"')
    .replace(/&apos;/g, "'")
    .replace(/&lt;/g, "<")
    .replace(/&gt;/g, ">")
    .replace(/&amp;/g, "&");
}

// A system word list is used only to decide whether a second/third word in a
// line belongs to an English phrase headword (e.g. "Brother in law") or is a
// stray romanization token (e.g. "Anxious kbok-lu").
const wordList = new Set();
for (const file of ["/usr/share/dict/words", "/usr/share/dict/linux.words"]) {
  if (fs.existsSync(file)) {
    for (const w of fs.readFileSync(file, "utf8").split("\n")) {
      wordList.add(w.trim().toLowerCase());
    }
    break;
  }
}
const isEnglish = (w) => wordList.size === 0 || wordList.has(w.toLowerCase());

const pages = [...html.matchAll(/<page width="([\d.]+)" height="([\d.]+)">([\s\S]*?)<\/page>/g)].map(
  (m) => {
    const words = [...m[3].matchAll(
      /<word xMin="([\d.\-]+)" yMin="([\d.\-]+)" xMax="([\d.\-]+)" yMax="([\d.\-]+)">([\s\S]*?)<\/word>/g,
    )].map((w) => ({
      x: +w[1],
      y: +w[2],
      x2: +w[3],
      y2: +w[4],
      t: decode(w[5]),
    }));
    return { width: +m[1], height: +m[2], words };
  },
);

function quantile(values, q) {
  if (!values.length) return null;
  const sorted = [...values].sort((a, b) => a - b);
  const i = Math.min(sorted.length - 1, Math.max(0, Math.round((sorted.length - 1) * q)));
  return sorted[i];
}

// The scan is skewed page to page, so the gutter shifts. Both columns keep a
// near-constant width (~183pt), so find the left margin from where rows start,
// then place the right margin one column-width to the right.
function columnGeometry(words) {
  const rows = [];
  for (const w of words) {
    if (w.y < 48) continue;
    let row = rows.find((r) => Math.abs(r.y - w.y) < 5);
    if (!row) {
      row = { y: w.y, words: [] };
      rows.push(row);
    }
    row.words.push(w);
  }
  const starts = [];
  for (const row of rows) {
    row.words.sort((a, b) => a.x - b.x);
    const x = row.words[0].x;
    if (x < 90) starts.push(x);
  }
  const left = quantile(starts, 0.1) ?? 20;
  const right = Math.min(245, Math.max(195, left + 183));
  return { left, right, boundary: right - 7 };
}

const HEADWORD_RE = /^([A-Z][A-Za-z'’\-]*(?:\s+[A-Za-z][A-Za-z'’\-]*){0,3})\s*,/;

function readHeadword(lineText, x, colThresholdL, colThresholdR, isLeft) {
  if (x > (isLeft ? colThresholdL : colThresholdR)) return null;
  const m = lineText.match(HEADWORD_RE);
  if (!m) return null;
  const words = m[1].split(/\s+/);
  const kept = [words[0]];
  for (const w of words.slice(1)) {
    // "Bale a" / "Chip a" are headword + romanization, not phrases.
    if (w.toLowerCase() === "a") break;
    if (!isEnglish(w) && !/^[A-Z]/.test(w)) break;
    kept.push(w);
  }
  return { headword: kept.join(" "), matchLength: m[0].length };
}

function cleanToken(tok) {
  let t = tok
    .replace(/[‐‑‒–—]/g, "-")
    .replace(/[“”]/g, '"')
    .replace(/[‘’]/g, "'");
  // Macgowan's superscript tone marks are inconsistently encoded in the text
  // layer; drop them rather than show corrupted marks.
  t = t.replace(/[\^"°`´]/g, "");
  t = t.replace(/[^\p{L}\p{N}'\-.,;:!?()\[\]/]/gu, "");
  if (!/[A-Za-z]/.test(t)) return "";
  if (/^[A-Za-z]$/.test(t)) return "";
  if (/^\d+$/.test(t)) return "";
  // Chinese glyphs in the broken text layer surface as short all-caps tokens.
  if (/^[A-Z]{1,3}[,.;:!?]?$/.test(t)) return "";
  if ((t.match(/\d/g) ?? []).length >= 2 && /[A-Z]/.test(t)) return "";
  return t;
}

function cleanBody(raw) {
  const tokens = raw
    .split(/\s+/)
    .map(cleanToken)
    .filter(Boolean);
  let text = tokens.join(" ");
  text = text
    .replace(/\s+([,.;:!?)\]])/g, "$1")
    .replace(/([(\[])\s+/g, "$1")
    .replace(/\s{2,}/g, " ")
    .replace(/^[\s,.;:!?\-]+/, "")
    .trim();
  return text;
}

// Chinese characters are not in the text layer; they are OCR'd from the page
// image by scripts/ocr-chinese.py, keyed by page | column | line y.
const OCR_FILES = [
  "data/raw/ocr-lines.json",
  ...fs.readdirSync("data/raw").filter((f) => /^ocr-shard\d+\.json$/.test(f)).map((f) => `data/raw/${f}`),
].filter((f) => fs.existsSync(f));
const ocrForPage = new Map(); // page -> Map(key -> chars)
let ocrDpi = null;
for (const file of OCR_FILES) {
  const ocr = JSON.parse(fs.readFileSync(file, "utf8"));
  ocrDpi ??= ocr.meta?.dpi ?? null;
  for (const [page, lines] of Object.entries(ocr.pages ?? {})) {
    ocrForPage.set(+page, new Map(Object.entries(lines)));
  }
}

function ocrLineChars(line) {
  return ocrForPage.get(line.page)?.get(line.key) ?? null;
}

/**
 * Chinese characters for an entry, in line order. The scan's text layer emits
 * extra fragment lines for the Chinese glyphs themselves; those sit a few
 * points below the line they belong to and would repeat its characters, so a
 * fragment whose band overlaps the previous line and carries almost no Latin
 * text is skipped.
 */
function chineseForEntry(entry) {
  const chunks = [];
  let prevBand = null;
  let prevChars = "";
  for (const { text, line } of entry.parts) {
    const chars = ocrLineChars(line);
    if (!chars) continue;
    const latin = (text.match(/[A-Za-z]/g) ?? []).length;
    const top = line.y - 2;
    const bottom = (line.y2 ?? line.y + 7) + 3;
    const overlap = prevBand
      ? Math.min(bottom, prevBand[1]) - Math.max(top, prevBand[0])
      : 0;
    const overlapFrac = overlap / Math.max(1, bottom - top);
    if (overlapFrac > 0.6 && (latin < 5 || chars === prevChars)) continue;
    chunks.push(chars);
    prevBand = [top, bottom];
    prevChars = chars;
  }
  return chunks.join(" ");
}

/**
 * Highlight boxes for an entry's lines on its page image, as percentages of
 * the page (left, top, width, height). One box per column band that the entry
 * touches, so entries that wrap across columns highlight each part.
 */
function regionForEntry(entry) {
  const lines = entry.parts
    .map((part) => part.line)
    .filter((line) => line.page === entry.page);
  if (!lines.length) return null;
  const width = lines[0].pageWidth;
  const height = lines[0].pageHeight;
  const clamp = (n) => Math.round(Math.max(0, Math.min(100, n)) * 10) / 10;
  const byCol = new Map();
  for (const line of lines) {
    const group = byCol.get(line.col) ?? {
      left: line.col === "L" ? line.leftMargin - 4 : line.boundary - 2,
      right:
        line.col === "L"
          ? line.boundary + 2
          : Math.min(line.pageWidth - 6, line.rightMargin + 186),
      y0: Infinity,
      y1: -Infinity,
    };
    group.y0 = Math.min(group.y0, line.y - 3);
    group.y1 = Math.max(group.y1, (line.y2 ?? line.y + 7) + 3);
    byCol.set(line.col, group);
  }
  return [...byCol.values()]
    .map((g) => ({
      x: clamp((g.left / width) * 100),
      y: clamp((g.y0 / height) * 100),
      w: clamp(((g.right - g.left) / width) * 100),
      h: clamp(((g.y1 - g.y0) / height) * 100),
    }))
    .sort((a, b) => a.y - b.y);
}

// Rebuild lines from positioned words, per column.
const allLines = [];
for (let p = 0; p < pages.length; p++) {
  const pageNo = p + 1;
  if (pageNo < FIRST_PAGE || pageNo > LAST_PAGE) continue;
  const { words } = pages[p];
  const body = words.filter((w) => w.y > 48 && w.y2 < pages[p].height - 8 && w.t.trim());
  const { left: leftMargin, right: rightMargin, boundary } = columnGeometry(body);

  const rows = [];
  for (const w of body) {
    const col = w.x < boundary ? "L" : "R";
    let row = rows.find(
      (r) => r.col === col && Math.abs(r.y - w.y) < 4.5 && Math.abs(r.y2 - w.y2) < 7,
    );
    if (!row) {
      row = { col, y: w.y, y2: w.y2, words: [] };
      rows.push(row);
    }
    row.words.push(w);
  }
  rows.sort((a, b) => (a.col === b.col ? a.y - b.y : a.col === "L" ? -1 : 1));

  for (const r of rows) {
    r.words.sort((a, b) => a.x - b.x);
    const text = r.words.map((w) => w.t).join(" ").replace(/\s+/g, " ").trim();
    if (!text) continue;
    allLines.push({
      page: pageNo,
      col: r.col,
      y: r.y,
      y2: r.y2,
      x: r.words[0].x,
      x2: Math.max(...r.words.map((w) => w.x2)),
      pageWidth: pages[p].width,
      pageHeight: pages[p].height,
      // The OCR pass keys every line by page + column + rounded y, so the two
      // runs must share this exact string.
      key: `${r.col}|${r.y.toFixed(1)}`,
      text,
      boundary,
      leftMargin,
      rightMargin,
    });
  }
}

const entries = [];
let current = null;
const rawLines = [];

const HEADER_RE = /^(?:\[\s*\d+\s*\]|\[\s*J?\s*\]|\d{1,3}|[A-Z]{2,4})$/;

for (const line of allLines) {
  // Page 1 of the dictionary carries the book's title block above the entries.
  if (line.page === FIRST_PAGE && line.y < 230) continue;
  if (HEADER_RE.test(line.text)) continue;
  if (/^[^A-Za-z]*$/.test(line.text)) continue;

  const isLeft = line.col === "L";
  const thresholdL = line.leftMargin + 20;
  const thresholdR = line.rightMargin + 14;
  const head = readHeadword(line.text, line.x, thresholdL, thresholdR, isLeft);

  if (head) {
    if (current) entries.push(current);
    const restOfLine = line.text
      .slice(head.matchLength)
      .replace(/^\s*[,;]\s*/, "")
      .trim();
    current = {
      headword: head.headword,
      page: line.page,
      pdfPage: line.page,
      parts: restOfLine ? [{ text: restOfLine, line }] : [],
      raw: [line.text],
    };
  } else if (current) {
    current.parts.push({ text: line.text, line });
    current.raw.push(line.text);
  }
}
if (current) entries.push(current);

// Hand the line boxes that belong to entries to the OCR pass; it crops those
// strips from the page image and reads the Chinese characters out of them.
const usedLines = new Map();
for (const e of entries) {
  for (const { line } of e.parts) {
    usedLines.set(`${line.page}|${line.key}`, {
      page: e.page,
      col: line.col,
      key: line.key,
      y: line.y,
      y2: line.y2,
      text: line.text,
    });
  }
}
const LINES_OUT = "data/raw/build-lines.json";
fs.mkdirSync(path.dirname(LINES_OUT), { recursive: true });
fs.writeFileSync(
  LINES_OUT,
  JSON.stringify({ lines: [...usedLines.values()].sort((a, b) => a.page - b.page || a.y - b.y) }),
);

// Dedupe ids, normalize, and drop obvious noise.
const seen = new Map();
const output = [];
for (const e of entries) {
  const headword = e.headword.replace(/\s+/g, " ").trim();
  if (!headword) continue;
  const letter = headword[0].toUpperCase();
  if (!/[A-Z]/.test(letter)) continue;

  // Drop stray romanization/garble lines that look like headwords.
  const bare = headword.replace(/[^A-Za-z]/g, "");
  if (!/[aeiouy]/i.test(bare) && !/^(?:A|I)$/.test(headword)) continue;
  if (/^[A-Z]{1,3}$/.test(headword) && !/^(?:A|I)$/.test(headword)) continue;
  if (headword.length === 2 && !isEnglish(headword)) continue;
  if (headword.split(" ").length > 3) continue;
  // A lone "A" or "I" is a genuine entry once; repeats are fragments of
  // longer headwords that the margin test misread.
  if (headword.length === 1 && seen.has(headword.toLowerCase())) continue;
  // "A kim tsun" / "A-ggrandise": romanization or a broken hyphen at the margin.
  if (/^A[\s-]/.test(headword)) continue;

  let body = "";
  for (const part of e.parts) {
    const next = part.text.trim();
    if (!next) continue;
    if (body.endsWith("-")) body += next;
    else body += (body ? " " : "") + next;
  }
  body = cleanBody(body);
  if (!body) continue;

  const chinese = chineseForEntry(e);
  const regions = regionForEntry(e);

  const key = headword.toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "");
  const n = (seen.get(key) ?? 0) + 1;
  seen.set(key, n);
  const id = n === 1 ? key : `${key}-${n}`;
  const printedPage = e.page - PAGE_OFFSET;
  output.push({
    id,
    headword,
    key,
    letter,
    page: printedPage,
    scanPage: e.page,
    body,
    ...(chinese ? { chinese } : {}),
    ...(regions ? { regions } : {}),
  });
  rawLines.push(JSON.stringify({ id, headword, page: printedPage, raw: e.raw.join("\n") }));
}

// Manual corrections live in content/edits.json — the git-tracked content of
// the admin CMS. Overrides are applied by id after extraction, so rerunning
// this build never loses reviewed edits. `verified` marks an entry a human
// has checked against the scan.
const EDITS_SRC = "content/edits.json";
let editsDoc = { version: 1, entries: {} };
if (fs.existsSync(EDITS_SRC)) {
  try {
    editsDoc = JSON.parse(fs.readFileSync(EDITS_SRC, "utf8"));
  } catch (err) {
    console.error(`warning: could not parse ${EDITS_SRC}: ${err.message}`);
  }
}
const edits = editsDoc.entries ?? {};
let editedCount = 0;
for (const entry of output) {
  const edit = edits[entry.id];
  if (!edit || typeof edit !== "object") continue;
  editedCount++;
  if (typeof edit.headword === "string" && edit.headword.trim()) {
    entry.headword = edit.headword.trim();
    const letter = entry.headword[0].toUpperCase();
    if (/[A-Z]/.test(letter)) entry.letter = letter;
  }
  if (typeof edit.body === "string") entry.body = edit.body;
  if (typeof edit.chinese === "string") {
    if (edit.chinese.trim()) entry.chinese = edit.chinese.trim();
    else delete entry.chinese;
  }
  if (edit.verified) entry.verified = true;
}

// The scan's text layer occasionally scrambles the order of nearby lines;
// sort the finished dataset so A–Z browsing matches the printed alphabet.
output.sort((a, b) => a.key.localeCompare(b.key));

const letters = {};
for (const e of output) letters[e.letter] = (letters[e.letter] ?? 0) + 1;

// The app's first paint needs only the list fields (headword, page, Chinese).
// The romanization/gloss text and the scan highlight boxes are much larger,
// so they ship as separate files the app loads in the background: older or
// slower phones stay fast, and offline caching stays small.
const meta = {
  title: "English and Chinese Dictionary of the Amoy Dialect",
  author: "Rev. J. Macgowan",
  year: 1883,
  source: `https://archive.org/details/${IA_ID}`,
  totalEntries: output.length,
  letters: Object.keys(letters)
    .sort()
    .map((letter) => ({ letter, count: letters[letter] })),
  note:
    "Automatically extracted from the scanned 1883 edition. English headwords and the Amoy romanization come from the PDF text layer; the Chinese characters are OCR'd from the page image and may contain recognition errors.",
  ocrCoverage: output.filter((e) => e.chinese).length,
  ocrDpi,
  verifiedCount: output.filter((e) => e.verified).length,
  editedCount,
};

const dataset = {
  meta,
  entries: output.map((entry) => ({
    id: entry.id,
    headword: entry.headword,
    key: entry.key,
    letter: entry.letter,
    page: entry.page,
    scanPage: entry.scanPage,
    ...(entry.chinese ? { chinese: entry.chinese } : {}),
  })),
};

const regions = {};
for (const entry of output) {
  if (entry.regions) {
    regions[entry.id] = entry.regions.map((r) => [r.x, r.y, r.w, r.h]);
  }
}
const searchText = output.map((entry) => entry.body ?? "");

fs.mkdirSync(path.dirname(OUT), { recursive: true });
const outDir = path.dirname(OUT);
fs.writeFileSync(OUT, JSON.stringify(dataset));
fs.writeFileSync(path.join(outDir, "regions.json"), JSON.stringify(regions));
fs.writeFileSync(path.join(outDir, "search-text.json"), JSON.stringify(searchText));
fs.writeFileSync(RAW_OUT, rawLines.join("\n") + "\n");
console.log(`entries: ${output.length}`);
console.log(`with Chinese: ${dataset.meta.ocrCoverage} (${Math.round((dataset.meta.ocrCoverage / output.length) * 100)}%)`);
console.log(`letters: ${dataset.meta.letters.map((l) => `${l.letter}:${l.count}`).join(" ")}`);
console.log(`size: ${(fs.statSync(OUT).size / 1024 / 1024).toFixed(2)} MB -> ${OUT}`);
console.log(`size: ${(fs.statSync(path.join(outDir, "regions.json")).size / 1024).toFixed(0)} KB -> regions.json`);
console.log(`size: ${(fs.statSync(path.join(outDir, "search-text.json")).size / 1024).toFixed(0)} KB -> search-text.json`);
