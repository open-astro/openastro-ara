### Fixed (focus)

- **The collimation check after autofocus now sees a shadow that is far off center** (#1134): it used to go silent when the shadow in the out-of-focus stars was 15 % or more off, which is when it matters most. Smaller errors read up to a third too large, so a good telescope could be called slightly off. Ara now finds the ring and the dark middle by their outlines.
- **A tilted mirror points to the correct side** (#1134): in small out-of-focus stars the direction could be the opposite one. Ara now reads a tilted mirror from the brighter side of the rings. The size then reads too small, so "slight" can be more than slight. A mirror tilted so far that the rings are no longer closed gets no verdict.
- **No collimation alarm from doubtful stars** (#1134): Ara says nothing when the stars do not agree, or when the profile says refractor.
- **The collimation check says which picture its clock position belongs to** (#1134): the shadow can change sides when the focuser passes focus. The card and the notification name the focuser position, and Ara always starts with a picture from the same side of focus.
- **The collimation card uses plain words, and Simple shows it too** (#1134): after an autofocus, in the Focus panel, upright and sideways. Before, Simple only got the notification, without a direction.
