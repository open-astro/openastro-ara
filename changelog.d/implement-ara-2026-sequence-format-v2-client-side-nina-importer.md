### Changed
- **NINA import checks the file first** (Sequencer, #2026): the importer looks up each NINA class, imports the three area containers with their children, and keeps anything Ara cannot run as a placeholder that is skipped. A file that is not a NINA sequence is refused before anything is uploaded; the confirm dialog lists what will not run before the upload.
