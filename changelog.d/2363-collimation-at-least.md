### Fixed (focus)

- **The collimation check says "at least" when the error can be larger** (#2363): with a tilted mirror one side of the out-of-focus stars is brighter, and the size that Ara reads is then too small. The card (Simple and Full) and the notification now say "at least 10 %", and "slight or more" in place of "slight", with the advice to check the collimation before you continue.
- **Less work for each picture** (#2363): Ara measured the dark middle of wide stars in every picture that it analyzed, also during a plan. Only the collimation check after an autofocus uses that, so now only autofocus pictures are measured.
