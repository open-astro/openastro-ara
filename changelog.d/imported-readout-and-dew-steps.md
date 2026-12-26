### Fixed (imported plans)
- **Set Readout Mode in an imported NINA plan works** (#1545): the step always failed its check ("Must be a value between 0 and -1"). It now sets the camera's readout mode between two exposures, and a mode that the camera does not have fails with the reason.
- **Dew Heater in an imported NINA plan works** (#1545): the step always said that the camera has no dew heater. It now switches the camera's own heater fully on or off, through the switch that carries the camera's serial number. Without such a switch it says what to connect.
- **Set USB Limit says why it cannot run** (#1545): ASCOM Alpaca has no such camera setting, so the step still fails, and now it tells you to remove it from the plan.
