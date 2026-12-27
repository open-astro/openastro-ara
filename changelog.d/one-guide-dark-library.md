### Added (guiding)
- **Choose what a guide dark build covers** (#2321): "Change" on the guide darks picks the shortest exposure, the longest exposure and the binning (1×1, 2×2 or both, as far as the camera can do it), and the time follows the choice. The choices start at what Ara guides with, so "Build guide darks" is all that is needed. During a build Ara says which dark it takes and how long is left. After it, the lengths, the binning and the day are there. **Build again** takes them anew at any time.

### Fixed (guiding)
- **Guide darks are built once for every page** (#2321): darks built from the Calibration page or from the guider's settings were not noted, so the Checklist asked for them again. All pages now use one build and one record. When the darks do not match, Ara says why: another guide camera, gain, temperature, binning or exposure, or darks that are too old.
- **Stop on a guide dark build keeps the darks that you had** (#2321): a build that is stopped or fails puts back the guider's darks, binning and exposure. A guider up to 3.1.0 first finishes the frames of its current exposure, and Ara says so.
- **A guide dark build and other work do not take the guide camera from each other** (#2321): a plan, guiding, the Guiding step and guide-camera focus do not start during a build, and a build does not start during them.
