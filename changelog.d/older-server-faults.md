### Fixed (devices)
- **A lost device is reported before it can come back**: a device that was connected again very fast could still be reported as lost a moment later, and Ara then acted on a loss that was over.
- **A dome without a shutter has no shutter fault**: Simple said "Shutter fault: open or close again." for such a dome all the time. It now shows what the dome does. A shutter that Ara cannot read is still a fault.

### Fixed (end of the night)
- **The camera warm-up does not end while the sensor still moves**: some drivers report 0 % cooler power while the cooler still works, and Ara then switched it off too early. The sensor must now also stand still.

### Fixed (guide logs)
- **A link in place of a guide log is not followed**: a link that replaced a log after Ara listed it could make Ara send another file.

### Fixed (plans)
- **The step count of a NINA plan is right in the Load dialog**: the lists that hold the steps counted as steps too, so a plan with 6 steps showed 11.

### Fixed (guiding)
- **Ara says at once that it may not restart the guider**: it knew within seconds, but said so after almost 4 minutes. It keeps looking for the guider meanwhile.
- **"Not reconnected" goes away when the guider connects**: the notice that the guider failed to recover, or is not connected, stayed after a later connect worked.
- **Guiding cannot be started while the Guiding step runs**: the step moves the mount and starts guiding itself. Simple now switches Start, Recalibrate and the Guiding Assistant off and says why; Standard shows the reason.
