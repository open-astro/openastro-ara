### Added

- **The shutdown window shows how far the camera has warmed up** (#1901): while the rig warms the camera, that step reads for example "now −4 °C, about 12 min". The temperature and the time follow the rig, in Simple Mode, on a phone and in Standard, in English and Brazilian Portuguese. An older rig does not send the time, so only the temperature shows. `GET /api/v1/end-night/status` has the new field `warm_minutes_left` for it.

### Changed

- **A shutdown no longer waits for a warmth the night does not have** (#1901): the camera was always warmed step by step to +10 °C, also when the air outside was colder and the sensor had long stopped getting warmer. Now the warm-up ends once the set-point is 2 °C above the sensor and the sensor got no warmer for two minutes with the cooler idle, and the cooler goes off. It is the same for the power button and for the shutdown of a rig nobody answers for. A cooler that still works is warmed to the end as before, a failed reading of the camera ends nothing, and the limit of 30 minutes stays.
