### Fixed (sequencer)
- **Importing a NINA sequence works again** (#2026): while connected, every import ended with "Couldn't import the sequence", because the app sent a format the server does not store yet (#2025). It now sends the format the server stores, edits and runs. A plan imported while offline can be sent too; one that an earlier build imported offline cannot, so delete that draft and import the file again.
- **The start, target and end areas of a NINA sequence run** (#2026): the server knew none of the three and skipped everything inside them, which in a NINA file is the whole plan. The app now imports them as ordinary containers.
- **A sequence shared from Ara can be imported** (#2026): the app refused its own shared files as "not a NINA sequence".
