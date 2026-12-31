### Added
- **Stop mount on every screen of Simple Mode** (#2500): while the mount moves by itself, "The mount is moving" shows among the messages with a Stop mount button. One tap stops the mount, also over a window, Settings, a page or the Monitor. It goes when the mount stands.

### Fixed
- **Ctrl+. or ⌘. twice stops a running plan from every screen of Simple Mode** (#2500): before, it worked only with the plan on screen, and not over a window or a page. A key held down counts as one press.
- **The Guiding Assistant's Stop no longer waits for another command** (#2500): it was off while another command was on its way, although the backlash test moves the mount. When it fails, a message says so and stays, with Send again.
- **A refused go to during polar alignment names a stop you can see** (#2500): it said "tap Stop Mount", also while no such button was on screen.
