### Fixed (focus)

- **The collimation check after autofocus now reads a telescope that is far off** (#1134): it used to go silent when the shadow in the out-of-focus stars was 15 % or more off centre, which is when it matters most. Smaller errors read up to a third too large, so a good telescope could be called slightly off. Ara now finds the ring and the dark middle by their outlines.
- **No collimation alarm from doubtful stars** (#1134): Ara says nothing when the stars do not agree, when the ring is brighter on one side but the shadow cannot be measured, or when the profile says refractor.
- **The collimation check says which picture its clock position belongs to** (#1134): the shadow changes sides when the focuser passes focus. The card and the notification name the focuser position, and Ara always starts with a picture from the same side of focus.
- **Simple shows the collimation card too** (#1134): after an autofocus, in the Focus panel, upright and sideways. Before, Simple only got the notification, without a direction.
