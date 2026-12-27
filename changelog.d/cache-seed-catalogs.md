### Fixed (CI)

- **The server build no longer fails when the sky catalog download has a hiccup** (packaging, CI): every CI run downloaded the nine sky catalogs of the `.deb` again, and one 503 answer failed the required "Server (build + cross-publish + Docker)" check. CI now keeps a copy until `packaging/seed-manifest.tsv` changes. `packaging/build-deb.sh` takes the folder in `SEED_CACHE_DIR` and still checks the checksum of every file. Without that variable it downloads the catalogs as before.
