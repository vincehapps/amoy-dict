const PAGES = [
  { file: "guide-1.jpg", label: "Page III" },
  { file: "guide-2.jpg", label: "Page IV" },
  { file: "guide-3.jpg", label: "Page V" },
  { file: "guide-4.jpg", label: "Page VI" },
  { file: "guide-5.jpg", label: "Page VII" },
];

/**
 * Scan view of the original introduction, including Macgowan's
 * "Orthography and pronunciation" guide. The pages are shown as images from
 * the PDF so the symbols and tone marks stay accurate.
 */
export default function Guide() {
  const appMode =
    typeof window !== "undefined" &&
    new URLSearchParams(window.location.search).get("app") === "1";
  return (
    <div className="app">
      <div className="page">
        <header className="masthead guide-head">
          <div className="masthead-top">
            <span className="eyebrow">Macgowan · 1883</span>
            <a className="guide-back" href={appMode ? "./?app=1" : "./"}>
              ← Back to dictionary
            </a>
          </div>
          <h1>
            Guide to <em>pronunciation</em>
          </h1>
          <p className="lede">
            These are scans of the original introduction, including
            Macgowan&apos;s &ldquo;Orthography and pronunciation&rdquo; section.
            They show how the letters, diphthongs, and tone marks in the
            dictionary are read. Click a page to open it at full size.
          </p>
        </header>

        <main className="guide-pages">
          {PAGES.map((page, index) => {
            const src = `${import.meta.env.BASE_URL}guide/${page.file}`;
            return (
              <figure className="guide-page" key={page.file}>
                {appMode ? (
                  <img
                    src={src}
                    alt={`Introduction, printed ${page.label}`}
                    loading={index === 0 ? "eager" : "lazy"}
                  />
                ) : (
                  <a href={src} target="_blank" rel="noreferrer">
                    <img
                      src={src}
                      alt={`Introduction, printed ${page.label}`}
                      loading={index === 0 ? "eager" : "lazy"}
                    />
                  </a>
                )}
                <figcaption>
                  {page.label} · {index === 0 ? "Introduction" : "Orthography and pronunciation"}
                </figcaption>
              </figure>
            );
          })}
        </main>

        {!appMode ? (
        <footer className="footer">
          <div className="footer-main">
            <p>
              <strong>Source.</strong>{" "}
              <a
                href="https://archive.org/details/cu31924023550878"
                target="_blank"
                rel="noreferrer"
              >
                English and Chinese Dictionary of the Amoy Dialect
              </a>{" "}
              (1883), Rev. J. Macgowan. Cornell University Library copy,
              digitized by the Internet Archive.
            </p>
          </div>
        </footer>
        ) : null}
      </div>
    </div>
  );
}
