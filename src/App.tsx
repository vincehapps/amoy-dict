import {
  useCallback,
  memo,
  useEffect,
  useMemo,
  useRef,
  useState,
  type FormEvent,
} from "react";
import {
  buildIndex,
  pageImagePath,
  scanUrl,
  searchEntries,
  type DictionaryData,
  type Entry,
  type EntryRegion,
  type LetterCount,
} from "./lib/dictionary";
import Guide from "./Guide";


const PAGE_SIZE = 120;

interface AppParams {
  q: string;
  letter: string;
  entry: string | null;
  page?: number | null;
  guide?: boolean;
  app?: boolean;
}

function readParams(): AppParams {
  const params = new URLSearchParams(window.location.search);
  const rawLetter = (params.get("letter") ?? "A").toUpperCase();
  const rawPage = Number(params.get("page"));
  return {
    q: params.get("q") ?? "",
    letter: /^[A-Z]$/.test(rawLetter) ? rawLetter : "A",
    entry: params.get("entry"),
    page: Number.isInteger(rawPage) && rawPage > 0 ? rawPage : null,
    guide: params.get("guide") === "1",
    app: params.get("app") === "1",
  };
}

function writeUrl(params: AppParams, mode: "push" | "replace" = "replace") {
  const search = new URLSearchParams();
  if (params.q.trim()) search.set("q", params.q.trim());
  search.set("letter", params.letter);
  if (params.entry) search.set("entry", params.entry);
  if (params.page) search.set("page", String(params.page));
  if (params.app || new URLSearchParams(window.location.search).get("app") === "1") {
    search.set("app", "1");
  }
  const url = `${window.location.pathname}?${search.toString()}`;
  window.history[mode === "push" ? "pushState" : "replaceState"](null, "", url);
}

function HighlightedHeadword({ text, query }: { text: string; query: string }) {
  const q = query.trim();
  if (!q) return <>{text}</>;
  const index = text.toLowerCase().indexOf(q.toLowerCase());
  if (index < 0) return <>{text}</>;
  return (
    <>
      {text.slice(0, index)}
      <mark>{text.slice(index, index + q.length)}</mark>
      {text.slice(index + q.length)}
    </>
  );
}

function ScanHighlights({ entry }: { entry: Entry }) {
  if (!entry.regions?.length) return null;
  return (
    <>
      {entry.regions.map((region, index) => (
        <span
          key={index}
          className="scan-highlight"
          style={{
            left: `${region.x}%`,
            top: `${region.y}%`,
            width: `${region.w}%`,
            height: `${region.h}%`,
          }}
        />
      ))}
    </>
  );
}

function ScanZoom({ entry, onClose }: { entry: Entry; onClose: () => void }) {
  const [scale, setScale] = useState(1);

  useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      if (event.key === "Escape") onClose();
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [onClose]);

  return (
    <div
      className="scan-modal"
      role="dialog"
      aria-modal="true"
      aria-label={`Scan of printed page ${entry.page}`}
      onClick={(event) => {
        if (event.target === event.currentTarget) onClose();
      }}
    >
      <div className="scan-modal-panel">
        <div className="scan-modal-bar">
          <span>Printed page {entry.page}</span>
          <div className="scan-modal-controls">
            <button
              type="button"
              onClick={() => setScale((value) => Math.max(1, value - 0.5))}
              disabled={scale <= 1}
            >
              −
            </button>
            <span className="scan-modal-scale">{Math.round(scale * 100)}%</span>
            <button
              type="button"
              onClick={() => setScale((value) => Math.min(4, value + 0.5))}
              disabled={scale >= 4}
            >
              +
            </button>
            <button type="button" onClick={onClose}>
              Close
            </button>
          </div>
        </div>
        <div className="scan-modal-scroll">
          <div
            className="scan-stage scan-stage-zoom"
            style={{ width: `${scale * 100}%` }}
          >
            <img
              src={pageImagePath(entry.page)}
              alt={`Scan of printed page ${entry.page}`}
              decoding="async"
            />
            <ScanHighlights entry={entry} />
          </div>
        </div>
      </div>
    </div>
  );
}

function EntryDetail({ entry, onBack, appMode }: { entry: Entry; onBack: () => void; appMode?: boolean }) {
  const [copied, setCopied] = useState(false);
  const [copiedChinese, setCopiedChinese] = useState(false);
  const [copiedScan, setCopiedScan] = useState(false);
  const [zoomOpen, setZoomOpen] = useState(false);
  const copyTimer = useRef<number | null>(null);

  useEffect(() => {
    return () => {
      if (copyTimer.current) window.clearTimeout(copyTimer.current);
    };
  }, []);

  function flash(setter: (value: boolean) => void) {
    setter(true);
    if (copyTimer.current) window.clearTimeout(copyTimer.current);
    copyTimer.current = window.setTimeout(() => setter(false), 1800);
  }

  async function copyLink() {
    const url = new URL(window.location.href);
    url.searchParams.set("letter", entry.letter);
    url.searchParams.set("entry", entry.id);
    try {
      await navigator.clipboard.writeText(url.toString());
      flash(setCopied);
    } catch {
      setCopied(false);
    }
  }

  async function copyChinese() {
    if (!entry.chinese) return;
    try {
      await navigator.clipboard.writeText(entry.chinese);
      flash(setCopiedChinese);
    } catch {
      setCopiedChinese(false);
    }
  }

  async function copyScanLink() {
    try {
      const url = new URL(pageImagePath(entry.page), window.location.origin);
      await navigator.clipboard.writeText(url.toString());
      flash(setCopiedScan);
    } catch {
      setCopiedScan(false);
    }
  }

  return (
    <article className="entry" aria-labelledby="entry-headword">
      <button className="detail-back" type="button" onClick={onBack}>
        ← Back to results
      </button>
      <div className="entry-kicker">
        <span className="entry-letter">{entry.letter}</span>
        <span>Page {entry.page}</span>
      </div>
      <h2 id="entry-headword">{entry.headword}</h2>
      <div className="entry-rule" aria-hidden="true">
        <span />
      </div>
      {entry.chinese ? (
        <p className="entry-chinese" lang="zh-Hant">
          {entry.chinese}
        </p>
      ) : null}
      <figure className="entry-scan">
        <button
          type="button"
          className="scan-open scan-stage"
          onClick={() => setZoomOpen(true)}
          aria-label={`Enlarge scan of printed page ${entry.page}`}
        >
                      <img
              src={pageImagePath(entry.page)}
              alt={`Scan of printed page ${entry.page}`}
              loading="lazy"
              decoding="async"
            />
          <ScanHighlights entry={entry} />
        </button>
        <figcaption>
          <span>Printed page {entry.page}</span>
          <span className="scan-caption-actions">
            <button type="button" onClick={() => setZoomOpen(true)}>
              Zoom in
            </button>
            <button type="button" onClick={copyScanLink}>
              {copiedScan ? "Page link copied" : "Copy page link"}
            </button>
          </span>
        </figcaption>
      </figure>
      <div className="entry-actions">
        {!appMode ? (
        <a
          className="source-link"
          href={scanUrl(entry)}
          target="_blank"
          rel="noreferrer"
        >
          View original page <span aria-hidden="true">↗</span>
        </a>
        ) : null}
        <button className="copy-button" type="button" onClick={copyLink}>
          {copied ? "Link copied" : "Copy link"}
        </button>
        {entry.chinese ? (
          <button className="copy-button" type="button" onClick={copyChinese}>
            {copiedChinese ? "Characters copied" : "Copy 汉字"}
          </button>
        ) : null}
      </div>
      {zoomOpen ? (
        <ScanZoom entry={entry} onClose={() => setZoomOpen(false)} />
      ) : null}
      <aside className="caveat">
        <strong>About this entry.</strong> The page scan above is shown from the
        1883 printed book. The Chinese characters are OCR'd from that scan, so
        recognition errors are possible — check the page image to verify.
      </aside>
    </article>
  );
}

function EmptyDetail({ total }: { total: number }) {
  return (
    <div className="empty-detail">
      <div className="empty-mark" aria-hidden="true">
        <span>A</span>
        <span>–</span>
        <span>Z</span>
      </div>
      <h2>Browse the dictionary</h2>
      <p>
        Search an English headword, or try an Amoy romanization such as{" "}
        <em>thiaⁿ</em>, <em>tsun</em>, or <em>khi</em>. Choose a letter above to
        read page by page.
      </p>
      <p className="empty-meta">{total.toLocaleString()} entries from the 1883 edition</p>
    </div>
  );
}

interface ResultRowProps {
  entry: Entry;
  selected: boolean;
  query: string;
  isSearching: boolean;
  onSelect: (entry: Entry) => void;
}

const ResultRow = memo(function ResultRow({
  entry,
  selected,
  query,
  isSearching,
  onSelect,
}: ResultRowProps) {
  return (
    <li>
      <button
        type="button"
        className={`result${selected ? " is-selected" : ""}`}
        onClick={() => onSelect(entry)}
        aria-current={selected ? "true" : undefined}
      >
        <span className="result-main">
          <span className="result-headword">
            <HighlightedHeadword
              text={entry.headword}
              query={isSearching ? query : ""}
            />
          </span>
          {entry.chinese && !query.match(/[\u3400-\u9fff]/) ? (
            <span className="result-chinese" lang="zh-Hant">
              {entry.chinese}
            </span>
          ) : null}
        </span>
        <span className="result-page" title={`Printed page ${entry.page}`}>
          p. {entry.page}
        </span>
      </button>
    </li>
  );
});

export default function App() {
  const [initialParams] = useState<AppParams>(readParams);
  if (initialParams.guide) return <Guide />;
  const [data, setData] = useState<DictionaryData | null>(null);
  const [regionsById, setRegionsById] = useState<Record<string, EntryRegion[]>>({});
  const [bodyTexts, setBodyTexts] = useState<string[] | null>(null);
  const [loadError, setLoadError] = useState(false);
  const [query, setQuery] = useState(initialParams.q);
  const [letter, setLetter] = useState(initialParams.letter);
  const [selectedId, setSelectedId] = useState<string | null>(
    initialParams.entry,
  );
  const [pageFilter, setPageFilter] = useState<number | null>(
    initialParams.page ?? null,
  );
  const [appMode] = useState<boolean>(initialParams.app ?? false);
  const [pageInput, setPageInput] = useState(
    initialParams.page ? String(initialParams.page) : "",
  );
  const [visible, setVisible] = useState(PAGE_SIZE);
  const inputRef = useRef<HTMLInputElement>(null);
  const autoSelected = useRef(false);

  useEffect(() => {
    let alive = true;
    fetch(`${import.meta.env.BASE_URL}dictionary.json`)
      .then((response) => {
        if (!response.ok) throw new Error(`HTTP ${response.status}`);
        return response.json() as Promise<DictionaryData>;
      })
      .then((dictionary) => {
        if (alive) setData(dictionary);
      })
      .catch(() => {
        if (alive) setLoadError(true);
      });
    return () => {
      alive = false;
    };
  }, []);

  // Highlight boxes and romanization search text are separate files so the
  // first load stays small. Fetch them after the entry list has rendered.
  useEffect(() => {
    if (!data) return;
    let alive = true;
    fetch(`${import.meta.env.BASE_URL}regions.json`)
      .then((response) => (response.ok ? response.json() : null))
      .then((raw: Record<string, number[][]> | null) => {
        if (!alive || !raw) return;
        const next: Record<string, EntryRegion[]> = {};
        for (const [id, boxes] of Object.entries(raw)) {
          next[id] = boxes.map(([x, y, w, h]) => ({ x, y, w, h }));
        }
        setRegionsById(next);
      })
      .catch(() => {});
    return () => {
      alive = false;
    };
  }, [data]);

  useEffect(() => {
    if (!data || bodyTexts) return;
    let alive = true;
    let timer = 0;
    const load = () => {
      fetch(`${import.meta.env.BASE_URL}search-text.json`)
        .then((response) => (response.ok ? response.json() : null))
        .then((texts: string[] | null) => {
          if (alive && Array.isArray(texts)) setBodyTexts(texts);
        })
        .catch(() => {});
    };
    if (typeof window.requestIdleCallback === "function") {
      const handle = window.requestIdleCallback(load, { timeout: 2000 });
      return () => {
        alive = false;
        window.cancelIdleCallback(handle);
      };
    }
    timer = window.setTimeout(load, 600);
    return () => {
      alive = false;
      window.clearTimeout(timer);
    };
  }, [data, bodyTexts]);

  useEffect(() => {
    const onPop = () => {
      const params = readParams();
      setQuery(params.q);
      setLetter(params.letter);
      setSelectedId(params.entry);
      setPageFilter(params.page ?? null);
      setPageInput(params.page ? String(params.page) : "");
      setVisible(PAGE_SIZE);
    };
    window.addEventListener("popstate", onPop);
    return () => window.removeEventListener("popstate", onPop);
  }, []);

  useEffect(() => {
    const onKeyDown = (event: KeyboardEvent) => {
      const target = event.target;
      if (
        event.key === "/" &&
        !(target instanceof HTMLInputElement) &&
        !(target instanceof HTMLTextAreaElement)
      ) {
        event.preventDefault();
        inputRef.current?.focus();
      }
    };
    window.addEventListener("keydown", onKeyDown);
    return () => window.removeEventListener("keydown", onKeyDown);
  }, []);

  const index = useMemo(
    () => (data ? buildIndex(data.entries, bodyTexts) : []),
    [data, bodyTexts],
  );
  const byId = useMemo(() => {
    const map = new Map<string, Entry>();
    for (const entry of data?.entries ?? []) map.set(entry.id, entry);
    return map;
  }, [data]);

  const trimmedQuery = query.trim();
  const isSearching = trimmedQuery.length > 0;

  const searchHits = useMemo(
    () => (isSearching ? searchEntries(index, trimmedQuery) : []),
    [index, trimmedQuery, isSearching],
  );
  const browseEntries = useMemo(
    () => (data ? data.entries.filter((entry) => entry.letter === letter) : []),
    [data, letter],
  );
  const pageEntries = useMemo(
    () =>
      data && pageFilter !== null
        ? data.entries.filter((entry) => entry.page === pageFilter)
        : [],
    [data, pageFilter],
  );
  const results: Entry[] = isSearching
    ? searchHits.map((hit) => hit.entry)
    : pageFilter !== null
      ? pageEntries
      : browseEntries;

  const selectedEntry = selectedId ? byId.get(selectedId) : undefined;
  const selectedWithRegions = useMemo(() => {
    if (!selectedEntry) return undefined;
    const regions = regionsById[selectedEntry.id];
    return regions ? { ...selectedEntry, regions } : selectedEntry;
  }, [selectedEntry, regionsById]);

  const selectEntry = useCallback(
    (entry: Entry, mode: "push" | "replace" = "push") => {
      setSelectedId(entry.id);
      writeUrl({ q: query, letter, entry: entry.id, page: pageFilter }, mode);
    },
    [query, letter, pageFilter],
  );

  useEffect(() => {
    if (!data || autoSelected.current) return;
    autoSelected.current = true;
    if (selectedId) return;
    if (initialParams.entry) return;
    if (initialParams.q.trim()) return;
    if (!window.matchMedia("(min-width: 960px)").matches) return;
    const first = data.entries.find((entry) => entry.letter === initialParams.letter);
    if (first) {
      setSelectedId(first.id);
      writeUrl(
        {
          q: "",
          letter: initialParams.letter,
          entry: first.id,
          page: initialParams.page ?? null,
        },
        "replace",
      );
    }
  }, [data, initialParams, selectedId]);

  function handleQuery(value: string) {
    setQuery(value);
    setPageFilter(null);
    setPageInput("");
    setVisible(PAGE_SIZE);
    setSelectedId(null);
    writeUrl({ q: value, letter, entry: null, page: null }, "replace");
  }

  function handleLetter(nextLetter: string) {
    setLetter(nextLetter);
    setQuery("");
    setPageFilter(null);
    setPageInput("");
    setVisible(PAGE_SIZE);
    setSelectedId(null);
    writeUrl({ q: "", letter: nextLetter, entry: null, page: null }, "replace");
  }

  function handlePageSubmit(event: FormEvent) {
    event.preventDefault();
    const page = Math.round(Number(pageInput));
    if (!Number.isFinite(page) || page < 1 || page > 598) return;
    setPageFilter(page);
    setPageInput(String(page));
    setQuery("");
    setVisible(PAGE_SIZE);
    setSelectedId(null);
    writeUrl({ q: "", letter, entry: null, page }, "push");
  }

  function clearPageFilter() {
    setPageFilter(null);
    setPageInput("");
    writeUrl({ q: query, letter, entry: null, page: null }, "replace");
  }

  function clearSearch() {
    handleQuery("");
    inputRef.current?.focus();
  }

  if (loadError) {
    return (
      <div className="status-screen">
        <p className="status-kicker">English–Amoy Dictionary</p>
        <h1>The dictionary could not be loaded.</h1>
        <p>Check that the dataset is present and reload the page.</p>
        <button type="button" onClick={() => window.location.reload()}>
          Try again
        </button>
      </div>
    );
  }

  if (!data) {
    return (
      <div className="status-screen" role="status" aria-live="polite">
        <p className="status-kicker">English–Amoy Dictionary</p>
        <h1>Opening the dictionary…</h1>
        <p>1883 · Amoy (Xiamen) Hokkien · Macgowan</p>
      </div>
    );
  }

  const letters: LetterCount[] = data.meta.letters;
  const shown = results.slice(0, visible);
  const remaining = results.length - shown.length;
  const headingLetter = letters.find((item) => item.letter === letter);

  return (
    <div className={`app${selectedEntry ? " has-selection" : ""}${appMode ? " app-mode" : ""}`}>
      <div className="page">
        {appMode ? (
          <header className="app-topbar">
            <span className="app-title">Amoy Dictionary</span>
            <span className="app-meta">
              {data.meta.totalEntries.toLocaleString()} entries
            </span>
            <a className="guide-link" href={`?guide=1${appMode ? "&app=1" : ""}`}>
              Guide
            </a>
          </header>
        ) : (
        <header className="masthead">
          <div className="masthead-top">
            <span className="eyebrow">Macgowan · 1883</span>
            <span className="edition">Amoy (Xiamen) Hokkien · First digital edition</span>
            <a className="guide-link" href="?guide=1">
              Pronunciation guide
            </a>
          </div>
          <h1>
            English–<em>Amoy</em> Dictionary
          </h1>
          <p className="lede">
            A searchable edition of Rev. J. Macgowan&apos;s{" "}
            <cite>English and Chinese Dictionary of the Amoy Dialect</cite>, with
            English headwords, the Chinese characters, and a scan of the page
            where each entry is found.
          </p>
          <div className="masthead-meta">
            <span>
              <strong>{data.meta.totalEntries.toLocaleString()}</strong> entries
            </span>
            <span className="dot" aria-hidden="true">·</span>
            <span>598 printed pages</span>
            <span className="dot" aria-hidden="true">·</span>
            <a href={data.meta.source} target="_blank" rel="noreferrer">
              Internet Archive scan ↗
            </a>
          </div>
        </header>
        )}

        <div className="toolbar">
          <div className="search-field">
            <svg
              className="search-icon"
              viewBox="0 0 20 20"
              aria-hidden="true"
            >
              <circle cx="8.5" cy="8.5" r="5.5" />
              <path d="m13 13 4.5 4.5" />
            </svg>
            <input
              ref={inputRef}
              type="search"
              value={query}
              onChange={(event) => handleQuery(event.target.value)}
              onKeyDown={(event) => {
                if (event.key === "Escape" && query) {
                  event.preventDefault();
                  clearSearch();
                }
              }}
              placeholder="Search English, 汉字, or Amoy romanization"
              aria-label="Search the dictionary"
              autoComplete="off"
              spellCheck={false}
            />
            {query ? (
              <button
                type="button"
                className="clear-search"
                onClick={clearSearch}
                aria-label="Clear search"
              >
                ×
              </button>
            ) : (
              <kbd className="search-hint">/</kbd>
            )}
          </div>

          <div className="alphabet" role="group" aria-label="Browse by letter">
            {letters.map((item) => (
              <button
                key={item.letter}
                type="button"
                className={`letter${
                  !isSearching && pageFilter === null && item.letter === letter
                    ? " is-active"
                    : ""
                }`}
                onClick={() => handleLetter(item.letter)}
                aria-pressed={
                  !isSearching && pageFilter === null && item.letter === letter
                }
                title={`${item.count.toLocaleString()} entries starting with ${item.letter}`}
              >
                {item.letter}
              </button>
            ))}
          </div>

          <form className="page-jump" onSubmit={handlePageSubmit}>
            <label htmlFor="page-jump-input">Go to printed page</label>
            <input
              id="page-jump-input"
              type="number"
              min={1}
              max={598}
              inputMode="numeric"
              value={pageInput}
              onChange={(event) => setPageInput(event.target.value)}
              placeholder="1–598"
            />
            <button type="submit">Go</button>
          </form>
        </div>

        <main className="workspace">
          <section className="results-pane" aria-label="Dictionary entries">
            <div className="results-head">
              <div>
                {isSearching ? (
                  <>
                    <p className="results-kicker">Search</p>
                    <p className="results-title">
                      {results.length.toLocaleString()}{" "}
                      {results.length === 1 ? "match" : "matches"} for “
                      {trimmedQuery}”
                    </p>
                  </>
                ) : pageFilter !== null ? (
                  <>
                    <p className="results-kicker">Browse</p>
                    <p className="results-title">
                      Page {pageFilter} · {results.length.toLocaleString()} entries
                    </p>
                  </>
                ) : (
                  <>
                    <p className="results-kicker">Browse</p>
                    <p className="results-title">
                      {letter} · {results.length.toLocaleString()} entries
                    </p>
                  </>
                )}
              </div>
              {!isSearching && pageFilter === null && headingLetter ? (
                <span className="results-range" aria-hidden="true">
                  {letter}
                </span>
              ) : null}
              {!isSearching && pageFilter !== null ? (
                <button
                  type="button"
                  className="page-clear"
                  onClick={clearPageFilter}
                >
                  Clear page
                </button>
              ) : null}
            </div>

            {results.length === 0 ? (
              <div className="empty-results">
                <h3>No entries found</h3>
                <p>
                  {pageFilter !== null && !isSearching
                    ? "No entries start on this printed page. Try another page number."
                    : "Try a shorter spelling, or search the romanization instead of the English word."}
                </p>
                {isSearching ? (
                  <button type="button" onClick={clearSearch}>
                    Clear search
                  </button>
                ) : null}
              </div>
            ) : (
              <>
                <ol className="results-list">
                  {shown.map((entry) => (
                    <ResultRow
                      key={entry.id}
                      entry={entry}
                      selected={entry.id === selectedId}
                      query={trimmedQuery}
                      isSearching={isSearching}
                      onSelect={selectEntry}
                    />
                  ))}
                </ol>
                {remaining > 0 ? (
                  <button
                    type="button"
                    className="show-more"
                    onClick={() => setVisible((count) => count + PAGE_SIZE)}
                  >
                    Show {Math.min(PAGE_SIZE, remaining)} more
                    <span>{remaining.toLocaleString()} remaining</span>
                  </button>
                ) : (
                  <p className="list-end">
                    End of {results.length.toLocaleString()}{" "}
                    {isSearching
                      ? "matches"
                      : pageFilter !== null
                        ? `entries on page ${pageFilter}`
                        : `entries for ${letter}`}
                  </p>
                )}
              </>
            )}
          </section>

          <section className="detail-pane" aria-label="Entry">
            {selectedWithRegions ? (
              <EntryDetail
                key={selectedWithRegions.id}
                entry={selectedWithRegions}
                appMode={appMode}
                onBack={() => {
                  setSelectedId(null);
                  writeUrl(
                    { q: query, letter, entry: null, page: pageFilter },
                    "replace",
                  );
                }}
              />
            ) : (
              <EmptyDetail total={data.meta.totalEntries} />
            )}
          </section>
        </main>

        {!appMode ? (
        <footer className="footer">
          <div className="footer-main">
            <p>
              <strong>Source.</strong>{" "}
              <a href={data.meta.source} target="_blank" rel="noreferrer">
                English and Chinese Dictionary of the Amoy Dialect
              </a>{" "}
              (1883), Rev. J. Macgowan. Cornell University Library copy,
              digitized by the Internet Archive.
            </p>
            <p className="footer-small">
              An independent prototype. Not affiliated with the Internet Archive
              or Cornell University.
            </p>
          </div>
          <details className="about">
            <summary>About this digital edition</summary>
            <div className="about-body">
              <p>
                The dictionary was built from the text layer of the scanned PDF.
                English headwords, glosses, and the Amoy romanization were
                extracted automatically and lightly cleaned; the text is not
                hand-corrected, so OCR errors and stray characters remain.
              </p>
              <p>
                The original&apos;s Chinese characters are printed as images in the
                PDF and carry no usable text, so they were OCR'd from the page
                images (300 dpi, line-by-line recognition) and attached to their
                entries. Being machine-read, they can contain misrecognised
                characters; every entry links to its page in the Internet
                Archive scan, where the printed Chinese can be checked.
              </p>
              <p>
                Macgowan&apos;s romanization is kept close to the printed source
                and is not converted to modern Pe̍h-ōe-jī. Superscript tone marks
                are omitted where the text layer garbled them.
              </p>
            </div>
          </details>
        </footer>
        ) : null}
      </div>
    </div>
  );
}
