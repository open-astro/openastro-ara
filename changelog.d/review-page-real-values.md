### Changed (setup wizard)
- **The review page shows the values your profile gets**: the last page of the profile setup wizard said "Not set" for things Ara already had a good value for, such as AlpacaBridge, plate solving, autofocus, file saving and the imaging defaults. It now reads your rig's settings, puts your choices on top and shows the result. Sections for a rotator or filter wheel you don't have are left out. Only a missing location still says "Not set", and it stands out. Without a rig, what you didn't choose reads "Ara's default"; if the rig can't be read you can try again, and Save works either way. The focal ratio now counts your reducer or Barlow. Long folder names have the full width on a phone, and the summary and the wizard's step titles are in Portuguese too. The same in Standard, in Simple and on a phone.

### Fixed (setup wizard)
- **The wizard's buttons are no longer cut off on a small phone or with large text**: Next or Save Profile takes a line of its own there.
- **A new name given after a save that partly failed is kept**: going back, renaming the profile and saving again left it under its first name.
- **Taking the filter wheel off again drops its filters**: they were still saved in the new profile.
