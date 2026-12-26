### Fixed (number fields)
- **A number field understands a decimal comma**: `3,76` is now 3.76 in every field, in the setup wizard, the Settings, the plan's steps, the guiding and polar alignment windows, the cooler and coordinates, in Simple and in Standard. Before, the wizard dropped the comma without a word, so `3,76` became 376, and most other fields put the old value back. On a phone whose number keys have a comma and no point, a decimal could not be typed at all.
- **A field for whole numbers no longer joins the digits around a comma or a point**: `1,5` became 15 in the wizard, the focuser target, the frame counts and the plan's steps. The field now refuses it.
- **A thousands comma still works in English**: `1,000` is one thousand there and 1.0 in Portuguese. `1,234.5` and `1.234,5` both read as 1234.5. Text that is not clearly one number is refused. A field that cannot hold a thousand, such as a latitude, an angle, a pixel size or the seconds of a coordinate, reads `17,312` as 17.312 in English too.
- **The setup wizard waits for a number that it cannot read**: the field says "Enter a number." or "Enter a whole number.", the saved number stays, and the step does not go on until the text is right. The form that adds an AlpacaBridge device waits in the same way.

### Changed (number fields)
- **In English, `2,500` in the Exposure field is now 2500 seconds**: it was 2.5 there before. The field shows the number that it took. Type `2.5` or `2,5` for two and a half seconds.
- **A pair of whole degrees needs a space after the comma**: type `10, 20`. `10,20` can also be one decimal number, so it is no longer read as coordinates.

### Changed (calibration)
- **Build dark library takes lists with decimal commas**: a semicolon may stand between the numbers, as in `0,5; 60`. In Portuguese the exposure and temperature fields ask for the semicolon.
