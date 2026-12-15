/* Service worker: keeps the app usable offline and fast on slow networks. */
const CACHE = "amoy-v3";
const MAX_IMAGES = 100;

function scoped(path) {
  return new URL(path, self.registration.scope).href;
}

self.addEventListener("install", (event) => {
  event.waitUntil(
    (async () => {
      const cache = await caches.open(CACHE);
      const files = [
        scoped("./"),
        scoped("dictionary.json"),
        scoped("regions.json"),
        scoped("search-text.json"),
      ];
      await Promise.allSettled(files.map((file) => cache.add(file)));
      await self.skipWaiting();
    })(),
  );
});

self.addEventListener("activate", (event) => {
  event.waitUntil(
    (async () => {
      const keys = await caches.keys();
      await Promise.all(
        keys.filter((key) => key.startsWith("amoy-") && key !== CACHE).map((key) => caches.delete(key)),
      );
      await self.clients.claim();
    })(),
  );
});

async function trimImages(cache) {
  const keys = await cache.keys();
  const images = keys.filter((request) => {
    const path = new URL(request.url).pathname;
    return path.includes("/pages/") || path.includes("/guide/");
  });
  const excess = images.length - MAX_IMAGES;
  for (let i = 0; i < excess; i++) {
    await cache.delete(images[i]);
  }
}

self.addEventListener("fetch", (event) => {
  const request = event.request;
  if (request.method !== "GET") return;
  const url = new URL(request.url);
  if (url.origin !== self.location.origin) return;

  if (request.mode === "navigate") {
    event.respondWith(
      (async () => {
        const cache = await caches.open(CACHE);
        try {
          const fresh = await fetch(request);
          if (fresh && fresh.ok) await cache.put(scoped("./"), fresh.clone());
          return fresh;
        } catch {
          const cached = (await cache.match(scoped("./"))) || (await cache.match(request));
          return cached || new Response("Offline", { status: 503, statusText: "Offline" });
        }
      })(),
    );
    return;
  }

  event.respondWith(
    (async () => {
      const cache = await caches.open(CACHE);
      const cached = await cache.match(request);
      const network = fetch(request)
        .then(async (response) => {
          if (response && response.ok && response.type === "basic") {
            await cache.put(request, response.clone());
            if (url.pathname.includes("/pages/") || url.pathname.includes("/guide/")) {
              await trimImages(cache);
            }
          }
          return response;
        })
        .catch(() => null);

      if (cached) {
        event.waitUntil(network);
        return cached;
      }
      const response = await network;
      return response || new Response("Offline", { status: 503, statusText: "Offline" });
    })(),
  );
});
