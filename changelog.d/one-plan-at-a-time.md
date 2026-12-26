### Breaking changes
- **A second plan does not start while another one is not over** (Sequencer, #1185): `POST /api/v1/sequences/{id}/start` answers 409 with the reason `another-plan-running`; before, both plans ran. **After upgrading:** a program of your own that starts plans must wait until the running plan is over, or stop it first.

### Fixed
- **A second plan no longer starts beside a running one** (Sequencer, #1185): while one plan ran, you could load a second one and press Run. Both then used the same mount, camera, filter wheel and guider. Now the second plan does not start. Ara says which plan is not over yet and opens that one, with its Pause and Stop. This is the same in Simple and in Standard, for calibration frames, and for the flats at the end of the night. After Stop, the last step of a plan can still need a moment to end; Ara does not hold back the next plan during that time.
- **Start in Simple always starts the list you made** (Simple, #1185): while another plan ran, Start now and the end of Preflight could show your list as started, and it was not.
- **You can change your list in Simple while another plan runs** (Simple, #1185): to remove, move or edit a target, or to add calibration frames, could fail then. Ara also said that a target was removed when the rig had not removed it.
- **A plan that does not stop no longer holds the rig for good** (Sequencer, #1185): when the last step of an aborted plan does not end, Ara ends the plan after 5 minutes and tells you to check the mount and the camera. Home, Park and other plans then work again.
