### Fixed (devices)
- **A lost device is reported before it can come back**: a device that was connected again very fast could still be reported as lost a moment later, and Ara then acted on a loss that was over.
- **A dome without a shutter has no shutter fault**: Simple said "Shutter fault: open or close again." for such a dome all the time. It now shows what the dome does. A shutter that Ara cannot read is still a fault.
