### Added
- **A Stop for the focuser and for the flat panel cover** (#2500): the Focuser window of Simple Mode shows a red Stop while the focuser moves, and the Flat panel window shows one in place of Open and Closed while the cover moves. In Standard Mode, and in All settings of Simple Mode, the Flat Panel page has Stop beside Open and Close. A cover that you stop part way says so, and it can open or close from there. If the focuser or the cover has no stop, the screen says that it cannot be stopped, once a stop has been tried.
- **Cancel autofocus on the Focuser settings page** (#2500): that page could start an autofocus and could not end it.

### Fixed
- **A stop of the focuser or of autofocus no longer waits, and a failed one stays on screen** (#2500): these buttons could be off, or do nothing, while another command was on its way. Now they are sent at once. When a stop fails or is lost, the message stays until you close it or a later stop works, and Send again sends it once more.

### Fixed (safety)
- **Emergency Stop stops the focuser and the flat panel cover** (#2500): it sent nothing to them. Now both stop where they are, right after the mount, and Ara does not move them back. The "Stop everything now?" window and the message after the stop name them, in both looks. If one of them does not answer, the message says that it may still be moving.
